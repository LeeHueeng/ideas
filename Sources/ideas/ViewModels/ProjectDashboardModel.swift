import SwiftUI
import UniformTypeIdentifiers

struct ActiveOperation: Identifiable, Hashable {
    let id = UUID()
    let kind: String      // "공고문 해석", "아이디어 조합", "최종 초안", "위키" …
    let cliName: String   // "Claude Code" etc.
    let detail: String    // 추가 컨텍스트 (모델/역할/숫자 등)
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
    }

    func bind(appState: AppState) {
        self.appState = appState
        let wiki = WikiManager(store: appState.store)
        self.wikiManager = wiki
        self.wikiOrchestrator = WikiOrchestrator(wikiManager: wiki)
        self.wikiOrchestrator.processRegistry = processRegistry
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
        do {
            let text = try DocumentParser.readText(from: url)
            let announcement = AnnouncementExtractor.extract(from: text, filename: url.lastPathComponent)
            project.announcement = announcement
            if let data = try? Data(contentsOf: url) {
                _ = wikiManager?.ingestAnnouncementSource(data: data, filename: url.lastPathComponent, for: project)
            }
            _ = wikiManager?.writeAnnouncementText(text, for: project)
            persist()
            statusMessage = "공고문을 불러왔습니다."
            importErrorMessage = nil
        } catch {
            importErrorMessage = "공고문 불러오기 실패: \(error.localizedDescription)"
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
            role: role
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

    func generateFinalDraft(for idea: Idea, tool: CLITool? = nil) async {
        let chosenTool = tool ?? appState?.cliTools.first(where: { $0.isEnabled })
        guard let chosenTool else {
            statusMessage = "사용 가능한 CLI가 없습니다."
            return
        }
        let prompt = PromptBuilder.buildFinalDraftPrompt(announcement: project.announcement, idea: idea)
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
            project.finalDraft = exec.stdout
            persist()
            statusMessage = "최종 초안을 갱신했습니다."
        } else {
            statusMessage = "초안 생성 실패: \(exec.stderr.prefix(120))"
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
