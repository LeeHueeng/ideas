import SwiftUI
import UniformTypeIdentifiers

struct ActiveOperation: Identifiable, Hashable {
    let id = UUID()
    let kind: String      // "공고문 해석", "아이디어 조합", "최종 초안", "위키" …
    let cliName: String   // "Claude Code" etc.
    /// Mutable so parallel ops can update the live "X/N 완료" progress text
    /// without recreating the entry (which would reset the elapsed clock).
    var detail: String
    let startedAt: Date
    let targetTab: ProjectTab?  // 클릭 시 점프할 탭
    /// Registry keys for the Process(es) backing this operation. For one-shot
    /// ops there's exactly one; for the parallel `executePlan` batch the
    /// individual runs register under their own runIDs and `processKeys` here
    /// is empty. The UI cancel path falls back to `cancelAllRuns` when this
    /// list is empty.
    var processKeys: [UUID] = []
}

@MainActor
final class ProjectDashboardModel: ObservableObject {
    @Published var project: Project
    @Published var tab: ProjectTab = .announcement
    @Published var orchestrator = CLIOrchestrator()
    @Published var wikiOrchestrator: WikiOrchestrator
    @Published var planItems: [RunPlanItem] = []
    @Published var statusMessage: String = ""
    @Published var importErrorMessage: String?
    @Published var wikiSnapshot: WikiSnapshot = .empty
    @Published var selectedWikiPageID: UUID?

    /// One-shot signal: when the user clicks an idea preview elsewhere in the
    /// app (e.g. mindmap detail pane), set this and switch to the Ideas tab.
    /// `IdeasView` watches it and copies the value into its own selection
    /// state, then clears it.
    @Published var pendingIdeaSelection: UUID?

    func jumpToIdea(_ id: UUID) {
        pendingIdeaSelection = id
        tab = .ideas
    }

    /// LLM 작업이 진행 중일 때 등록되는 항목들. UI는 이 배열을 보고
    /// 항상 보이는 진행 배너를 그린다.
    @Published var activeOperations: [ActiveOperation] = []

    @discardableResult
    func beginOperation(kind: String, cliName: String, detail: String = "", targetTab: ProjectTab? = nil, processKeys: [UUID] = []) -> UUID {
        let op = ActiveOperation(kind: kind, cliName: cliName, detail: detail, startedAt: Date(), targetTab: targetTab, processKeys: processKeys)
        activeOperations.append(op)
        return op.id
    }

    func endOperation(_ id: UUID) {
        activeOperations.removeAll { $0.id == id }
    }

    /// Live progress update — used by parallel ops to show "3/5 완료" as each
    /// child finishes. Doesn't touch the `startedAt` clock.
    func updateOperationDetail(_ id: UUID, detail: String) {
        guard let idx = activeOperations.firstIndex(where: { $0.id == id }) else { return }
        activeOperations[idx].detail = detail
    }

    /// Shared by orchestrator + all one-shot CLI calls so the banner's stop
    /// button can reach every spawned process.
    let processRegistry = ProcessRegistry()

    /// Stop a single operation. For batch ops (`executePlan`) the
    /// orchestrator's per-run registry keys are used; for one-shots the
    /// `processKeys` recorded on the ActiveOperation is used.
    func cancelOperation(_ opID: UUID, force: Bool) {
        guard let op = activeOperations.first(where: { $0.id == opID }) else { return }
        if op.processKeys.isEmpty {
            // Batch operation — cancel all registered runs. Currently this
            // matches the only batch flow (executePlan).
            processRegistry.terminateAll(force: force)
        } else {
            for key in op.processKeys {
                processRegistry.terminate(key, force: force)
            }
        }
    }

    /// One specific run in the parallel idea-generation batch (the orchestrator
    /// tracks them as `activeRuns`).
    func cancelRun(_ runID: UUID, force: Bool) {
        processRegistry.terminate(runID, force: force)
    }

    /// Hard cancel — every CLI process this dashboard knows about.
    func cancelAllCLI(force: Bool) {
        processRegistry.terminateAll(force: force)
    }

    var hasCancellableWork: Bool {
        !activeOperations.isEmpty ||
            orchestrator.activeRuns.contains(where: { $0.status == .running })
    }

    private weak var appState: AppState?
    private var wikiManager: WikiManager?

    /// In-flight debounce task for `persist()`. Cancelled on every new mutation
    /// so we collapse bursts of changes (rapid keystrokes, streaming stdout
    /// chunks) into a single disk write.
    private var persistTask: Task<Void, Never>?

    init(project: Project) {
        self.project = project
        // WikiManager needs a store, which we get from AppState on bind.
        // For initial wiring, use a temporary disposable WikiOrchestrator that we replace.
        let tempStore = ProjectStore()
        let tempWiki = WikiManager(store: tempStore)
        self.wikiOrchestrator = WikiOrchestrator(wikiManager: tempWiki)
        self.wikiManager = tempWiki
        self.orchestrator.processRegistry = processRegistry
        self.wikiOrchestrator.processRegistry = processRegistry
        // Make sure the landing tab matches the project kind — competition
        // projects open on 공고문, helper projects on 도우미.
        self.tab = ProjectTab.tabs(for: project.kind).first ?? .announcement
    }

    func bind(appState: AppState) {
        self.appState = appState
        let wiki = WikiManager(store: appState.store)
        self.wikiManager = wiki
        self.wikiOrchestrator = WikiOrchestrator(wikiManager: wiki)
        self.wikiOrchestrator.processRegistry = processRegistry

        // One-shot migration for helper projects created before the
        // helperInput field was unified into announcement.rawText. Once
        // moved, subsequent edits flow through the announcement model and
        // all downstream code (prompts, mindmap, wiki) sees the memo.
        if project.kind == .ideaHelper,
           !project.helperInput.isEmpty,
           project.announcement.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            project.announcement.rawText = project.helperInput
            project.helperInput = ""
        }

        wiki.ensureLayout(for: project)
        if planItems.isEmpty {
            seedPlan(appState: appState)
        }
        refreshWikiSnapshot()
    }

    func seedPlan(appState: AppState) {
        let enabledTools = appState.cliTools.filter { $0.isEnabled }
        let pool = enabledTools.isEmpty ? appState.cliTools : enabledTools
        guard !pool.isEmpty else {
            planItems = []
            return
        }
        var items: [RunPlanItem] = []
        let roles = appState.roles
        var ti = 0
        for role in roles.prefix(min(roles.count, 8)) {
            let tool = pool[ti % pool.count]
            items.append(RunPlanItem(cliTool: tool, role: role, enabled: ti < 5))
            ti += 1
        }
        planItems = items
    }

    func addPlanItem() {
        guard let appState else { return }
        guard let firstTool = appState.cliTools.first else { return }
        guard let firstRole = appState.roles.first else { return }
        planItems.append(RunPlanItem(cliTool: firstTool, role: firstRole, enabled: true))
    }

    func removePlanItem(_ item: RunPlanItem) {
        planItems.removeAll { $0.id == item.id }
    }

    // MARK: - File import

    func importAnnouncement(url: URL) {
        // Run the parse off the main actor — image OCR through Vision can
        // block for several hundred ms on a busy poster, which would otherwise
        // stall the UI in `.fileImporter`'s completion callback.
        let isImage = DocumentParser.imageExtensions.contains(url.pathExtension.lowercased())
        if isImage {
            statusMessage = "이미지 OCR 진행 중…"
        }
        let filename = url.lastPathComponent
        Task { [weak self] in
            do {
                let text = try await Task.detached(priority: .userInitiated) {
                    try DocumentParser.readText(from: url)
                }.value
                let data = try? Data(contentsOf: url)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let announcement = AnnouncementExtractor.extract(from: text, filename: filename)
                    self.project.announcement = announcement
                    if let data {
                        _ = self.wikiManager?.ingestAnnouncementSource(data: data, filename: filename, for: self.project)
                    }
                    _ = self.wikiManager?.writeAnnouncementText(text, for: self.project)

                    // Validation mode: the imported file IS the proposal we
                    // want to evaluate. Stamp it as a FinalDraft too so the
                    // user can hit 평가 추가 right away without re-importing
                    // from the 최종 기획 tab.
                    if self.project.kind == .validation {
                        let baseTitle = (filename as NSString).deletingPathExtension
                        let draft = FinalDraft(
                            ideaID: nil,
                            ideaTitle: baseTitle.isEmpty ? "(가져온 기획서)" : baseTitle,
                            cliName: "가져옴",
                            content: text
                        )
                        self.project.finalDrafts.insert(draft, at: 0)
                    }

                    self.persist()
                    self.statusMessage = isImage
                        ? "이미지 OCR 완료 (\(text.count)자)"
                        : (self.project.kind == .validation
                            ? "기획서를 불러왔습니다. 최종 기획 탭에도 추가됨."
                            : "공고문을 불러왔습니다.")
                    self.importErrorMessage = nil
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.importErrorMessage = "공고문 불러오기 실패: \(error.localizedDescription)"
                    self?.statusMessage = ""
                }
            }
        }
    }

    /// Sends the raw announcement text to the chosen CLI and asks it to
    /// extract structured fields. Useful when the heuristic extractor missed
    /// things due to broken PDF formatting.
    func interpretAnnouncement(with tool: CLITool) async {
        let raw = project.announcement.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            statusMessage = "공고문 원본 텍스트가 비어 있습니다. 먼저 파일을 업로드하세요."
            return
        }
        let prompt = PromptBuilder.buildAnnouncementExtractPrompt(rawText: raw)
        let request = CLIExecutionRequest(
            tool: tool,
            prompt: prompt,
            timeout: orchestrator.ideaTimeout,
            workingDirectory: wikiManager?.projectRoot(for: project)
        )
        let adapter = CLIAdapterFactory.adapter(for: tool.kind)
        statusMessage = "\(tool.name)으로 공고문 자동 해석 중…"
        let procKey = UUID()
        let opID = beginOperation(
            kind: "공고문 해석",
            cliName: tool.name,
            detail: "원문 \(raw.count)자",
            targetTab: .announcement,
            processKeys: [procKey]
        )
        defer { endOperation(opID) }
        let exec = await CLIExecutor.run(
            request: request,
            adapter: adapter,
            registry: processRegistry,
            registryKey: procKey
        )

        guard !exec.stdout.isEmpty else {
            statusMessage = "해석 실패: \(exec.stderr.prefix(120))"
            return
        }
        guard let parsed = parseAnnouncementJSON(exec.stdout) else {
            statusMessage = "해석 결과를 JSON으로 파싱하지 못했습니다. 원문을 확인하세요."
            return
        }
        var a = project.announcement
        let merge: (String, String) -> String = { newVal, oldVal in
            newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? oldVal : newVal
        }
        a.title = merge(parsed.title, a.title)
        a.host = merge(parsed.host, a.host)
        a.topic = merge(parsed.topic, a.topic)
        a.participantTarget = merge(parsed.participantTarget, a.participantTarget)
        a.deliverables = merge(parsed.deliverables, a.deliverables)
        a.criteria = merge(parsed.criteria, a.criteria)
        a.schedule = merge(parsed.schedule, a.schedule)
        a.restrictions = merge(parsed.restrictions, a.restrictions)
        project.announcement = a
        _ = wikiManager?.writeAnnouncementText(a.rawText, for: project)
        persist()
        statusMessage = "공고문 해석 완료 (필드 자동 채움)"
    }

    private struct ParsedAnnouncementJSON: Decodable {
        var title: String = ""
        var host: String = ""
        var topic: String = ""
        var participant_target: String = ""
        var deliverables: String = ""
        var criteria: String = ""
        var schedule: String = ""
        var restrictions: String = ""
    }

    private struct ExtractedAnnouncement {
        var title: String
        var host: String
        var topic: String
        var participantTarget: String
        var deliverables: String
        var criteria: String
        var schedule: String
        var restrictions: String
    }

    private func parseAnnouncementJSON(_ raw: String) -> ExtractedAnnouncement? {
        // Re-use ResultParser's tolerant JSON extraction helpers conceptually.
        let candidates: [String] = [
            raw.trimmingCharacters(in: .whitespacesAndNewlines),
            stripFence(raw) ?? "",
            firstJSONObject(in: raw) ?? ""
        ].filter { !$0.isEmpty }

        for candidate in candidates {
            if let data = candidate.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(ParsedAnnouncementJSON.self, from: data) {
                return ExtractedAnnouncement(
                    title: parsed.title,
                    host: parsed.host,
                    topic: parsed.topic,
                    participantTarget: parsed.participant_target,
                    deliverables: parsed.deliverables,
                    criteria: parsed.criteria,
                    schedule: parsed.schedule,
                    restrictions: parsed.restrictions
                )
            }
        }
        return nil
    }

    private func stripFence(_ text: String) -> String? {
        let pattern = "```(?:json)?\\s*([\\s\\S]*?)```"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        if let match = regex.firstMatch(in: text, options: [], range: range),
           match.numberOfRanges >= 2,
           let inner = Range(match.range(at: 1), in: text) {
            return String(text[inner])
        }
        return nil
    }

    private func firstJSONObject(in text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escape = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if escape { escape = false } else if ch == "\\" && inString {
                escape = true
            } else if ch == "\"" {
                inString.toggle()
            } else if !inString {
                if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    func addReference(url: URL) {
        guard let data = try? Data(contentsOf: url) else {
            importErrorMessage = "참고자료 로드 실패: \(url.lastPathComponent)"
            return
        }
        _ = wikiManager?.addReference(data: data, filename: url.lastPathComponent, for: project)
        refreshWikiSnapshot()
        statusMessage = "참고자료를 추가했습니다."
    }

    func addNote(name: String, text: String) {
        _ = wikiManager?.writeNote(text: text, name: name, for: project)
        refreshWikiSnapshot()
        statusMessage = "메모를 저장했습니다."
    }

    // MARK: - Runs

    func executePlan() async {
        guard !planItems.contains(where: { $0.enabled }) else {
            let enabledCount = planItems.filter { $0.enabled }.count
            statusMessage = "AI 작업을 병렬 실행 중…"
            let opID = beginOperation(
                kind: "아이디어 생성",
                cliName: "병렬 실행",
                detail: "\(enabledCount)개 작업",
                targetTab: .run
            )
            defer { endOperation(opID) }
            let (runs, ideas) = await orchestrator.runPlan(
                plan: planItems,
                announcement: project.announcement,
                projectID: project.id,
                projectKind: project.kind,
                techStack: project.techStack,
                runNotes: project.runNotes,
                workingDirectory: wikiManager?.projectRoot(for: project)
            )
            project.runs.append(contentsOf: runs)
            project.ideas.append(contentsOf: ideas)
            persist()
            statusMessage = "완료: 아이디어 \(ideas.count)개 수집"
            return
        }
        statusMessage = "실행할 AI 작업이 없습니다. 적어도 하나 이상 활성화하세요."
    }

    func toggleFavorite(_ idea: Idea) {
        if project.favoriteIdeaIDs.contains(idea.id) {
            project.favoriteIdeaIDs.remove(idea.id)
        } else {
            project.favoriteIdeaIDs.insert(idea.id)
        }
        persist()
    }

    func updateIdea(_ idea: Idea) {
        if let idx = project.ideas.firstIndex(where: { $0.id == idea.id }) {
            project.ideas[idx] = idea
            persist()
        }
    }

    func deleteIdea(_ idea: Idea) {
        project.ideas.removeAll { $0.id == idea.id }
        project.favoriteIdeaIDs.remove(idea.id)
        persist()
    }

    func deleteIdeas(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        project.ideas.removeAll { ids.contains($0.id) }
        for id in ids { project.favoriteIdeaIDs.remove(id) }
        persist()
        statusMessage = "\(ids.count)개 아이디어를 삭제했습니다."
    }

    func combineIdeas(_ ideas: [Idea], tool: CLITool? = nil, role: Role? = nil) async {
        guard ideas.count >= 2 else {
            statusMessage = "두 개 이상의 아이디어를 선택하세요."
            return
        }
        let chosenTool = tool ?? appState?.cliTools.first(where: { $0.isEnabled })
        guard let chosenTool else {
            statusMessage = "사용 가능한 CLI가 없습니다."
            return
        }
        let prompt = PromptBuilder.buildCombinePrompt(
            announcement: project.announcement,
            ideas: ideas,
            role: role,
            runNotes: project.runNotes
        )
        let request = CLIExecutionRequest(
            tool: chosenTool,
            prompt: prompt,
            timeout: orchestrator.ideaTimeout,
            workingDirectory: wikiManager?.projectRoot(for: project)
        )
        let adapter = CLIAdapterFactory.adapter(for: chosenTool.kind)
        let roleLabel = role.map { " · \($0.name)" } ?? ""
        statusMessage = "\(chosenTool.name)\(roleLabel)으로 \(ideas.count)개 아이디어 조합 중…"
        let procKey = UUID()
        let opID = beginOperation(
            kind: "아이디어 조합",
            cliName: chosenTool.name,
            detail: "\(ideas.count)개\(roleLabel)",
            targetTab: .ideas,
            processKeys: [procKey]
        )
        defer { endOperation(opID) }
        let exec = await CLIExecutor.run(
            request: request,
            adapter: adapter,
            registry: processRegistry,
            registryKey: procKey
        )
        if exec.exitCode == 0 || !exec.stdout.isEmpty {
            var idea = ResultParser.parse(
                rawOutput: exec.stdout,
                cliName: chosenTool.name,
                roleName: role?.name ?? "조합",
                runID: UUID()
            )
            idea.isCombined = true
            project.ideas.insert(idea, at: 0)
            project.favoriteIdeaIDs.insert(idea.id)
            persist()
            statusMessage = "조합 아이디어를 추가했습니다."
        } else {
            statusMessage = "조합 실패: \(exec.stderr.prefix(120))"
        }
    }

    /// Single-idea draft. Appends to `project.finalDrafts` rather than
    /// overwriting — the user can keep multiple drafts side-by-side.
    func generateFinalDraft(for idea: Idea, tool: CLITool? = nil) async {
        let chosenTool = tool ?? appState?.cliTools.first(where: { $0.isEnabled })
        guard let chosenTool else {
            statusMessage = "사용 가능한 CLI가 없습니다."
            return
        }
        let prompt = PromptBuilder.buildFinalDraftPrompt(announcement: project.announcement, idea: idea, kind: project.kind, techStack: project.techStack, runNotes: project.runNotes)
        let request = CLIExecutionRequest(
            tool: chosenTool,
            prompt: prompt,
            timeout: orchestrator.ideaTimeout,
            workingDirectory: wikiManager?.projectRoot(for: project)
        )
        let adapter = CLIAdapterFactory.adapter(for: chosenTool.kind)
        statusMessage = "\(chosenTool.name)으로 최종 초안 생성 중…"
        let procKey = UUID()
        let opID = beginOperation(
            kind: "최종 초안",
            cliName: chosenTool.name,
            detail: idea.title.isEmpty ? "(제목 없음)" : idea.title,
            targetTab: .finalDraft,
            processKeys: [procKey]
        )
        defer { endOperation(opID) }
        let exec = await CLIExecutor.run(
            request: request,
            adapter: adapter,
            registry: processRegistry,
            registryKey: procKey
        )
        if !exec.stdout.isEmpty {
            appendDraft(
                content: exec.stdout,
                sourceIdea: idea,
                cliName: chosenTool.name
            )
            persist()
            statusMessage = "최종 초안을 추가했습니다."
        } else {
            statusMessage = "초안 생성 실패: \(exec.stderr.prefix(120))"
        }
    }

    /// Parallel: generate one draft per selected idea using the same CLI.
    /// Each finished draft is appended as it arrives so the user sees the
    /// Final Draft list growing in real time.
    func generateFinalDraftsParallel(for ideas: [Idea], tool: CLITool) async {
        guard !ideas.isEmpty else { return }
        statusMessage = "\(tool.name)으로 \(ideas.count)개 초안 병렬 생성 중…"
        // One umbrella op for the banner, plus per-idea registry keys so each
        // child run can be stopped individually from the banner detail view.
        let procKeys = ideas.map { _ in UUID() }
        let opID = beginOperation(
            kind: "최종 초안 × \(ideas.count)",
            cliName: tool.name,
            detail: "병렬",
            targetTab: .finalDraft,
            processKeys: procKeys
        )
        defer { endOperation(opID) }

        let announcement = project.announcement
        let kind = project.kind
        let techStack = project.techStack
        let runNotes = project.runNotes
        let workingDir = wikiManager?.projectRoot(for: project)
        let timeout = orchestrator.ideaTimeout
        let adapter = CLIAdapterFactory.adapter(for: tool.kind)
        let registry = processRegistry
        let toolName = tool.name

        // Stream results as each CLI finishes so the user immediately sees
        // drafts populating the list, and the op's `detail` shows live
        // "N/total 완료" progress.
        let total = ideas.count
        var added = 0
        var completed = 0
        await withTaskGroup(of: (Idea, String?).self) { group in
            for (i, idea) in ideas.enumerated() {
                let procKey = procKeys[i]
                let toolCopy = tool
                group.addTask {
                    let prompt = PromptBuilder.buildFinalDraftPrompt(
                        announcement: announcement,
                        idea: idea,
                        kind: kind,
                        techStack: techStack,
                        runNotes: runNotes
                    )
                    let req = CLIExecutionRequest(
                        tool: toolCopy,
                        prompt: prompt,
                        timeout: timeout,
                        workingDirectory: workingDir
                    )
                    let exec = await CLIExecutor.run(
                        request: req,
                        adapter: adapter,
                        registry: registry,
                        registryKey: procKey
                    )
                    return (idea, exec.stdout.isEmpty ? nil : exec.stdout)
                }
            }
            for await (idea, content) in group {
                completed += 1
                if let content {
                    appendDraft(content: content, sourceIdea: idea, cliName: toolName)
                    added += 1
                }
                updateOperationDetail(opID, detail: "\(completed)/\(total) 완료")
            }
        }
        if added > 0 { persist() }
        statusMessage = "초안 \(added)/\(total) 완료"
    }

    /// Single helper to materialise a new FinalDraft and prepend it to the
    /// project's list. Latest draft sits at the top.
    private func appendDraft(content: String, sourceIdea: Idea?, cliName: String) {
        let draft = FinalDraft(
            ideaID: sourceIdea?.id,
            ideaTitle: sourceIdea?.title.isEmpty == false
                ? sourceIdea!.title
                : (project.kind == .ideaHelper ? "메모 기반 초안" : "(제목 없음)"),
            cliName: cliName,
            roleName: sourceIdea?.sourceRole,
            content: content
        )
        project.finalDrafts.insert(draft, at: 0)
    }

    /// 외부 파일(.md / .txt / .pdf / 이미지)을 읽어서 FinalDraft 한 건을
    /// 만들어 추가한다. PDF·이미지는 `DocumentParser`가 OCR/추출까지 처리.
    /// 반환값은 새로 만든 draft의 id — 호출자가 즉시 선택할 수 있게.
    func importFinalDraft(url: URL) async -> UUID? {
        let filename = url.lastPathComponent
        let baseTitle = (filename as NSString).deletingPathExtension
        let text = await Task.detached(priority: .userInitiated) { () -> String? in
            try? DocumentParser.readText(from: url)
        }.value
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let draft = FinalDraft(
            ideaID: nil,
            ideaTitle: baseTitle.isEmpty ? "(가져온 초안)" : baseTitle,
            cliName: "가져옴",
            roleName: nil,
            content: text
        )
        project.finalDrafts.insert(draft, at: 0)
        persist()
        statusMessage = "초안 \"\(draft.ideaTitle)\"을(를) 추가했습니다."
        return draft.id
    }

    func deleteFinalDraft(_ id: UUID) {
        project.finalDrafts.removeAll { $0.id == id }
        // Cascade — the evaluations point at draftID, so they're orphaned
        // unless we remove them too.
        project.draftEvaluations.removeAll { $0.draftID == id }
        persist()
    }

    func updateFinalDraftContent(id: UUID, content: String) {
        guard let idx = project.finalDrafts.firstIndex(where: { $0.id == id }) else { return }
        project.finalDrafts[idx].content = content
        project.finalDrafts[idx].updatedAt = Date()
        persist()
    }

    // MARK: - Draft evaluation (judges)

    /// 동시 N명의 심사위원이 한 기획서를 채점하게 한다. 각 심사 결과는
    /// `project.draftEvaluations`에 append되며, 한 명 끝날 때마다 UI가
    /// 갱신되도록 main actor로 hop한다.
    func evaluateDraftParallel(draft: FinalDraft, judges: [Role], tool: CLITool) async {
        guard !judges.isEmpty else { return }
        statusMessage = "\(judges.count)명의 심사위원이 평가 중…"
        let procKeys = judges.map { _ in UUID() }
        let opID = beginOperation(
            kind: "초안 평가 × \(judges.count)",
            cliName: tool.name,
            detail: draft.ideaTitle,
            targetTab: .finalDraft,
            processKeys: procKeys
        )
        defer { endOperation(opID) }

        let projectKind = project.kind
        let criteria = project.judgeCriteria
        let workingDir = wikiManager?.projectRoot(for: project)
        let timeout = orchestrator.ideaTimeout
        let adapter = CLIAdapterFactory.adapter(for: tool.kind)
        let registry = processRegistry
        let toolName = tool.name
        // Pass either the full announcement summary (competition) or the
        // raw memo (helper) so the judge has the same context the writer had.
        let context: String = {
            switch projectKind {
            case .competition: return project.announcement.summaryBlock
            case .ideaHelper:  return project.announcement.rawText
            case .validation:  return project.announcement.rawText
            }
        }()
        let draftSnapshot = draft

        // Stream as each judge finishes — the user sees evaluation cards
        // appearing live in the right pane and the op detail ticks up.
        let total = judges.count
        var completed = 0
        var okCount = 0
        await withTaskGroup(of: DraftEvaluation.self) { group in
            for (i, role) in judges.enumerated() {
                let procKey = procKeys[i]
                let toolCopy = tool
                group.addTask {
                    let prompt = PromptBuilder.buildJudgePrompt(
                        draft: draftSnapshot,
                        role: role,
                        criteria: criteria,
                        kind: projectKind,
                        announcementContext: context
                    )
                    let req = CLIExecutionRequest(
                        tool: toolCopy,
                        prompt: prompt,
                        timeout: timeout,
                        workingDirectory: workingDir
                    )
                    let exec = await CLIExecutor.run(
                        request: req,
                        adapter: adapter,
                        registry: registry,
                        registryKey: procKey
                    )
                    return JudgeResultParser.parse(
                        rawOutput: exec.stdout,
                        draftID: draftSnapshot.id,
                        judgeRoleName: role.name,
                        cliName: toolName,
                        expectedCriteria: criteria
                    )
                }
            }
            for await ev in group {
                completed += 1
                project.draftEvaluations.append(ev)
                if !ev.parseFailed { okCount += 1 }
                updateOperationDetail(opID, detail: "\(completed)/\(total) 완료")
            }
        }
        persist()
        statusMessage = "평가 완료 (\(okCount)/\(total) 성공)"
    }

    func deleteEvaluation(_ id: UUID) {
        project.draftEvaluations.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Idea helper mode

    /// 아이디어 도우미용: 메모(이제 `announcement.rawText`에 통합)를 받아
    /// CLI에게 기획서를 다듬도록 요청. 결과는 `project.finalDraft`에 저장.
    func generateHelperDraft(tool: CLITool? = nil) async {
        let memo = project.announcement.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !memo.isEmpty else {
            statusMessage = "메모가 비어있습니다. 먼저 아이디어를 적어주세요."
            return
        }
        let chosenTool = tool ?? appState?.cliTools.first(where: { $0.isEnabled })
        guard let chosenTool else {
            statusMessage = "사용 가능한 CLI가 없습니다."
            return
        }
        let prompt = PromptBuilder.buildHelperDraftPrompt(
            memo: project.announcement.rawText,
            previousDraft: project.latestFinalDraft?.content,
            runNotes: project.runNotes
        )
        let request = CLIExecutionRequest(
            tool: chosenTool,
            prompt: prompt,
            timeout: orchestrator.ideaTimeout,
            workingDirectory: wikiManager?.projectRoot(for: project)
        )
        let adapter = CLIAdapterFactory.adapter(for: chosenTool.kind)
        statusMessage = "\(chosenTool.name)으로 기획서 작성 중…"
        let procKey = UUID()
        let opID = beginOperation(
            kind: "기획서 작성",
            cliName: chosenTool.name,
            detail: "메모 \(memo.count)자",
            targetTab: .finalDraft,
            processKeys: [procKey]
        )
        defer { endOperation(opID) }
        let exec = await CLIExecutor.run(
            request: request,
            adapter: adapter,
            registry: processRegistry,
            registryKey: procKey
        )
        if !exec.stdout.isEmpty {
            appendDraft(content: exec.stdout, sourceIdea: nil, cliName: chosenTool.name)
            persist()
            statusMessage = "기획서 초안을 추가했습니다."
        } else {
            statusMessage = "기획서 생성 실패: \(exec.stderr.prefix(120))"
        }
    }

    // MARK: - Wiki

    func refreshWikiSnapshot() {
        guard let wikiManager else { return }
        wikiSnapshot = wikiManager.snapshot(for: project)
    }

    func runWikiTask(_ kind: WikiTaskKind, tool: CLITool, role: Role?, instruction: String) async {
        let req = WikiTaskRequest(kind: kind, userInstruction: instruction, tool: tool, role: role)
        statusMessage = "위키 작업 시작: \(kind.displayName)"
        let detail = role.map { "\($0.name)" } ?? kind.displayName
        let procKey = UUID()
        let opID = beginOperation(
            kind: "위키 — \(kind.displayName)",
            cliName: tool.name,
            detail: detail,
            targetTab: .wiki,
            processKeys: [procKey]
        )
        defer { endOperation(opID) }
        let run = await wikiOrchestrator.run(request: req, project: project, registryKey: procKey)
        if run.status == .completed {
            statusMessage = "위키 갱신 완료 (\(run.changedFiles.count)개 파일)"
        } else {
            statusMessage = "위키 작업 실패: \(run.errorMessage ?? "(미상)")"
        }
        refreshWikiSnapshot()
    }

    func openProjectInFinder() {
        guard let url = wikiManager?.projectRoot(for: project) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openWikiInFinder() {
        guard let url = wikiManager?.wikiDirectory(for: project) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Persistence

    /// Debounced save. Hot paths (typing in a TextField, ResultParser writing
    /// idea fields, stdout chunks streaming in) call this many times per
    /// second — encoding the whole Project JSON + atomic-writing it on every
    /// call was the second-biggest stall after `Text.textSelection`.
    func persist() {
        persistTask?.cancel()
        let snapshot = project
        persistTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            await self?.flushPersist(snapshot)
        }
    }

    /// Skip the debounce — used by destructive ops (delete project, etc.) and
    /// app teardown so the file is on disk by the time we leave the screen.
    func persistImmediately() {
        persistTask?.cancel()
        appState?.updateProject(project)
    }

    private func flushPersist(_ snapshot: Project) async {
        guard let appState else { return }
        // Update the in-memory list on the main actor (cheap), then encode
        // and write the JSON to disk on a detached background task so the
        // ~600 KB atomic-write doesn't stall the UI.
        appState.updateProjectInMemory(snapshot)
        let store = appState.store
        await Task.detached(priority: .utility) { () -> Void in
            _ = store.save(project: snapshot)
        }.value
    }
}
