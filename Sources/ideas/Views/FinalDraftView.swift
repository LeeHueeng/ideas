import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 다중 초안 리스트 + 본문 뷰. 좌측 사이드바에서 초안 하나를 고르면 우측
/// 패널에 마크다운 렌더링 / 편집기를 보여준다.
struct FinalDraftView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @EnvironmentObject var appState: AppState

    @State private var renderMarkdown = true
    @State private var selectedDraftID: UUID?
    @State private var confirmingDelete: UUID?
    @State private var showingJudgeSheet = false
    @State private var rightPaneMode: RightPaneMode = .content
    @State private var showingImporter = false
    @State private var importing = false
    @State private var importError: String?

    // Export state.
    @State private var selectedForExport: Set<UUID> = []
    @State private var exportingPDF = false
    @State private var exportError: String?
    @State private var exportProgress: (done: Int, total: Int)?

    private enum RightPaneMode: String, CaseIterable, Identifiable {
        case content, evaluations
        var id: String { rawValue }
        var label: String {
            switch self {
            case .content: return "내용"
            case .evaluations: return "평가"
            }
        }
        var icon: String {
            switch self {
            case .content: return "doc.richtext"
            case .evaluations: return "gavel"
            }
        }
    }

    /// Most recent first.
    private var drafts: [FinalDraft] {
        dashboard.project.finalDrafts.sorted { $0.updatedAt > $1.updatedAt }
    }

    private var selectedDraft: FinalDraft? {
        guard let id = selectedDraftID else { return drafts.first }
        return drafts.first(where: { $0.id == id }) ?? drafts.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if drafts.isEmpty {
                emptyState
            } else {
                HSplitView {
                    draftList
                    draftContent
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $showingJudgeSheet) {
            if let draft = selectedDraft {
                JudgePickerSheet(dashboard: dashboard, draft: draft)
                    .environmentObject(appState)
            }
        }
        .onChange(of: drafts.map(\.id)) { _, newIDs in
            // Auto-select the most recent when the list grows / current
            // selection got deleted.
            if selectedDraftID == nil || !(newIDs.contains(selectedDraftID ?? UUID())) {
                selectedDraftID = newIDs.first
            }
        }
        .confirmationDialog(
            "이 초안을 삭제할까요?",
            isPresented: Binding(
                get: { confirmingDelete != nil },
                set: { if !$0 { confirmingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("삭제", role: .destructive) {
                if let id = confirmingDelete {
                    dashboard.deleteFinalDraft(id)
                }
                confirmingDelete = nil
            }
            Button("취소", role: .cancel) { confirmingDelete = nil }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("최종 기획").font(.title2.weight(.semibold))
                if let err = importError ?? exportError {
                    Text(err).font(.caption).foregroundStyle(.red).lineLimit(2)
                } else {
                    Text("AI로 만들거나 파일을 가져온 기획서를 평가하고, MD/PDF로 내보낼 수 있어요.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if importing || exportingPDF {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    if importing {
                        Text("가져오는 중…")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let p = exportProgress, p.total > 1 {
                        Text("PDF 만드는 중 (\(p.done)/\(p.total))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("PDF 만드는 중…")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Picker("", selection: $renderMarkdown) {
                Image(systemName: "doc.richtext").tag(true)
                Image(systemName: "chevron.left.forwardslash.chevron.right").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(width: 90)
            .help(renderMarkdown ? "원문/편집 보기" : "렌더링 보기")

            exportMenu

            // External import — 사용자가 이미 작성한 .md / .txt / .pdf /
            // 이미지(OCR)를 그대로 초안 슬롯에 꽂아넣어서 같은 평가 파이프라인을
            // 태울 수 있게 한다.
            Button {
                importError = nil
                showingImporter = true
            } label: {
                Label("초안 추가하기", systemImage: "tray.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .disabled(importing)
            .help("MD / TXT / RTF / PDF / 이미지 파일을 초안으로 가져옵니다. 가져온 초안도 평가를 받을 수 있어요.")
        }
        .padding(16)
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [
                .pdf, .plainText, .text, .rtf,
                UTType(filenameExtension: "md") ?? .plainText,
                .image, .png, .jpeg, .heic, .tiff
            ],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                importing = true
                Task {
                    var imported = 0
                    var failures: [String] = []
                    for url in urls {
                        if let newID = await dashboard.importFinalDraft(url: url) {
                            imported += 1
                            selectedDraftID = newID
                        } else {
                            failures.append(url.lastPathComponent)
                        }
                    }
                    importing = false
                    if !failures.isEmpty {
                        importError = "가져오지 못한 파일: " + failures.joined(separator: ", ")
                    } else if imported == 0 {
                        importError = "내용이 비어 있어 가져오지 못했습니다."
                    }
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
    }

    /// "내보내기" header menu — Markdown / PDF × 선택분 / 전체 조합.
    private var exportMenu: some View {
        Menu {
            let selectedCount = selectedForExport.count
            let allCount = drafts.count
            Section("선택한 \(selectedCount)개") {
                Button {
                    exportMarkdown(scope: .selected)
                } label: { Label("Markdown (.md)", systemImage: "doc.text") }
                    .disabled(selectedCount == 0)
                Button {
                    exportPDF(scope: .selected)
                } label: { Label("PDF (.pdf)", systemImage: "doc.richtext") }
                    .disabled(selectedCount == 0)
            }
            Section("전체 \(allCount)개") {
                Button {
                    exportMarkdown(scope: .all)
                } label: { Label("Markdown (.md)", systemImage: "doc.text") }
                    .disabled(allCount == 0)
                Button {
                    exportPDF(scope: .all)
                } label: { Label("PDF (.pdf)", systemImage: "doc.richtext") }
                    .disabled(allCount == 0)
            }
        } label: {
            Label("내보내기", systemImage: "square.and.arrow.up")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(drafts.isEmpty || exportingPDF)
        .help("선택한 초안만 골라서, 또는 전체를 한 파일로 묶어 내보냅니다. 푸터에 'hueeng ideas' 표기가 들어갑니다.")
    }

    private enum ExportScope { case selected, all }

    private func draftsForExport(_ scope: ExportScope) -> [FinalDraft] {
        switch scope {
        case .all:
            return drafts
        case .selected:
            return drafts.filter { selectedForExport.contains($0.id) }
        }
    }

    private func exportFilename(_ scope: ExportScope, ext: String) -> String {
        let base = dashboard.project.name.isEmpty ? "기획서" : dashboard.project.name
        let chosen = draftsForExport(scope)
        if chosen.count == 1, let single = chosen.first {
            let safe = single.ideaTitle.replacingOccurrences(of: "/", with: "-")
            return "\(safe).\(ext)"
        }
        return "\(base)-기획서모음.\(ext)"
    }

    private func exportMarkdown(scope: ExportScope) {
        let chosen = draftsForExport(scope)
        guard !chosen.isEmpty else { return }
        exportError = nil
        let body = ExportFooter.combinedMarkdown(chosen, projectName: dashboard.project.name)
        let fullText = body + ExportFooter.markdownTrailer
        guard let data = fullText.data(using: .utf8) else {
            exportError = "Markdown 변환 실패"
            return
        }
        let mdType = UTType(filenameExtension: "md") ?? .plainText
        runSavePanel(
            defaultName: exportFilename(scope, ext: "md"),
            contentTypes: [mdType, .plainText],
            data: data
        )
    }

    private func exportPDF(scope: ExportScope) {
        let chosen = draftsForExport(scope)
        guard !chosen.isEmpty else { return }
        exportError = nil
        let title = chosen.count == 1
            ? chosen[0].ideaTitle
            : "\(dashboard.project.name) — 기획서 모음"
        let filename = exportFilename(scope, ext: "pdf")

        // Build per-section input. Each draft renders as its own small PDF
        // and the chunks get merged by PDFKit — that way one 200-page job
        // doesn't beachball the main thread; we yield between sections so
        // the spinner can update.
        let sections: [(title: String, markdown: String)] = chosen.enumerated().map { (i, draft) in
            let header: String
            if chosen.count > 1 {
                header = "# \(i + 1). \(draft.ideaTitle)\n\n_출처 CLI: \(draft.cliName)" +
                        (draft.roleName.map { " · \($0)" } ?? "") + "_\n\n"
            } else {
                header = ""
            }
            return (title: draft.ideaTitle, markdown: header + draft.content)
        }

        exportingPDF = true
        exportProgress = (0, sections.count)
        Task { @MainActor in
            let data = await MarkdownToPDF.renderSections(
                sections,
                jobTitle: title,
                onProgress: { done, total in
                    exportProgress = (done, total)
                }
            )
            exportingPDF = false
            exportProgress = nil
            guard let data else {
                exportError = "PDF 생성 실패"
                return
            }
            runSavePanel(defaultName: filename, contentTypes: [.pdf], data: data)
        }
    }

    /// macOS NSSavePanel — we use this instead of SwiftUI's `.fileExporter`
    /// because chaining multiple fileExporter modifiers on the same view
    /// (one per format) is flaky on macOS and silently fails to present.
    @MainActor
    private func runSavePanel(defaultName: String, contentTypes: [UTType], data: Data) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = contentTypes
        panel.nameFieldStringValue = defaultName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            exportError = "저장 실패: \(error.localizedDescription)"
        }
    }

    private var draftList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("초안 \(drafts.count)개")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                if !selectedForExport.isEmpty {
                    Text("· \(selectedForExport.count) 선택")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
                if selectedForExport.count == drafts.count && !drafts.isEmpty {
                    Button("해제") { selectedForExport.removeAll() }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                } else {
                    Button("모두 선택") {
                        selectedForExport = Set(drafts.map { $0.id })
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                    .disabled(drafts.isEmpty)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(drafts) { draft in
                        DraftRow(
                            draft: draft,
                            isSelected: draft.id == (selectedDraftID ?? drafts.first?.id),
                            isChecked: selectedForExport.contains(draft.id),
                            onTap: { selectedDraftID = draft.id },
                            onToggleCheck: {
                                if selectedForExport.contains(draft.id) {
                                    selectedForExport.remove(draft.id)
                                } else {
                                    selectedForExport.insert(draft.id)
                                }
                            },
                            onDelete: { confirmingDelete = draft.id }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .frame(minWidth: 260, idealWidth: 300, maxWidth: 360, maxHeight: .infinity)
        .background(Color.secondary.opacity(0.04))
    }

    @ViewBuilder
    private var draftContent: some View {
        if let draft = selectedDraft {
            VStack(spacing: 0) {
                rightPaneToolbar(for: draft)
                Divider()
                Group {
                    switch rightPaneMode {
                    case .content:
                        contentBody(for: draft)
                    case .evaluations:
                        EvaluationsPane(
                            dashboard: dashboard,
                            draft: draft,
                            onAddJudges: { showingJudgeSheet = true }
                        )
                    }
                }
            }
        } else {
            ContentUnavailableView("초안을 선택하세요", systemImage: "doc.text")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func contentBody(for draft: FinalDraft) -> some View {
        if renderMarkdown {
            ScrollView {
                MarkdownView(text: draft.content)
                    .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TextEditor(text: Binding(
                get: { draft.content },
                set: { dashboard.updateFinalDraftContent(id: draft.id, content: $0) }
            ))
            .font(.system(.body, design: .monospaced))
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func rightPaneToolbar(for draft: FinalDraft) -> some View {
        HStack(spacing: 10) {
            Picker("", selection: $rightPaneMode) {
                ForEach(RightPaneMode.allCases) { m in
                    Label(m.label, systemImage: m.icon).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)

            let evals = dashboard.project.evaluations(for: draft.id)
            if !evals.isEmpty {
                Text("평가 \(evals.count)건")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                showingJudgeSheet = true
            } label: {
                Label("평가 추가", systemImage: "gavel")
            }
            .buttonStyle(.bordered)
            .help("선택한 심사위원들이 이 초안을 동시에 채점합니다.")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.book.closed")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("아직 작성된 초안이 없습니다")
                .font(.title3.weight(.semibold))
            Text("아이디어 탭에서 카드를 골라 \"초안 N개 생성\"을 누르면\n선택한 모든 아이디어에 대해 병렬로 초안을 만들어줍니다.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)
            Button {
                dashboard.tab = .ideas
            } label: {
                Label("아이디어 탭으로", systemImage: "lightbulb")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

/// Right-pane view that aggregates and lists judge evaluations for one draft.
private struct EvaluationsPane: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    let draft: FinalDraft
    let onAddJudges: () -> Void

    private var evaluations: [DraftEvaluation] {
        dashboard.project.evaluations(for: draft.id).sorted { $0.createdAt > $1.createdAt }
    }

    /// Average score across all evaluations, keyed by criterion. Criteria
    /// missing from some evaluations are still included — they're averaged
    /// over whichever judges actually rated them.
    private var aggregates: [(criterion: String, average: Double, count: Int)] {
        var sums: [String: (sum: Int, count: Int)] = [:]
        for ev in evaluations {
            for score in ev.scores where score.score > 0 {
                let prev = sums[score.criterion] ?? (0, 0)
                sums[score.criterion] = (prev.sum + score.score, prev.count + 1)
            }
        }
        // Preserve user's criteria order, then any extras the judges added.
        var ordered: [(String, Double, Int)] = []
        for c in dashboard.project.judgeCriteria {
            if let v = sums[c] {
                ordered.append((c, Double(v.sum) / Double(v.count), v.count))
            }
        }
        for (k, v) in sums where !dashboard.project.judgeCriteria.contains(k) {
            ordered.append((k, Double(v.sum) / Double(v.count), v.count))
        }
        return ordered
    }

    var body: some View {
        if evaluations.isEmpty {
            emptyState
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summarySection
                    ForEach(evaluations) { ev in
                        EvaluationCard(
                            evaluation: ev,
                            onDelete: { dashboard.deleteEvaluation(ev.id) }
                        )
                    }
                }
                .padding(16)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "gavel")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("아직 평가가 없습니다")
                .font(.title3.weight(.semibold))
            Text("\"평가 추가\"를 눌러 심사위원 몇 명을 고르면\n그들이 동시에 이 초안을 채점합니다.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)
            Button {
                onAddJudges()
            } label: {
                Label("평가 추가", systemImage: "gavel")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("항목별 평균").font(.subheadline.weight(.semibold))
                Spacer()
                Text("심사위원 \(evaluations.count)명")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            VStack(spacing: 6) {
                ForEach(aggregates, id: \.criterion) { row in
                    HStack(spacing: 10) {
                        Text(row.criterion)
                            .font(.callout)
                            .frame(width: 110, alignment: .leading)
                        ProgressView(value: row.average / 5.0)
                            .progressViewStyle(.linear)
                            .tint(scoreColor(row.average))
                        Text(String(format: "%.1f", row.average))
                            .font(.callout.monospacedDigit().weight(.medium))
                            .frame(width: 32, alignment: .trailing)
                        Text("/5")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text("(\(row.count))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(width: 28, alignment: .leading)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
        }
    }

    private func scoreColor(_ s: Double) -> Color {
        switch s {
        case ..<2.0: return .red
        case ..<3.0: return .orange
        case ..<4.0: return .yellow
        default:     return .green
        }
    }
}

private struct EvaluationCard: View {
    let evaluation: DraftEvaluation
    let onDelete: () -> Void
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if expanded {
                if evaluation.parseFailed {
                    parseFailedBlock
                } else {
                    scoresGrid
                    if !evaluation.commentary.isEmpty {
                        block(title: "총평", body: evaluation.commentary)
                    }
                    bulletBlock(title: "강점", items: evaluation.strengths, tint: .green)
                    bulletBlock(title: "약점", items: evaluation.weaknesses, tint: .red)
                    bulletBlock(title: "보완 제안", items: evaluation.suggestions, tint: .accentColor)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.18), lineWidth: 0.5))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.fill.viewfinder")
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(evaluation.judgeRoleName).font(.subheadline.weight(.semibold))
                HStack(spacing: 4) {
                    Text(evaluation.cliName).font(.caption2.weight(.medium))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                        .foregroundStyle(Color.accentColor)
                    if let avg = evaluation.averageScore {
                        Text(String(format: "평균 %.1f / 5", avg))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            Menu {
                Button(role: .destructive, action: onDelete) {
                    Label("평가 삭제", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var scoresGrid: some View {
        VStack(spacing: 4) {
            ForEach(evaluation.scores) { score in
                HStack(spacing: 8) {
                    Text(score.criterion)
                        .font(.caption.weight(.medium))
                        .frame(width: 110, alignment: .leading)
                    scoreDots(score.score)
                    Text("\(score.score)/5")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                    Text(score.reason)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func scoreDots(_ s: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { i in
                Circle()
                    .fill(i <= s ? scoreColor(s) : Color.secondary.opacity(0.18))
                    .frame(width: 8, height: 8)
            }
        }
    }

    private func scoreColor(_ s: Int) -> Color {
        switch s {
        case ..<2: return .red
        case 2: return .orange
        case 3: return .yellow
        default: return .green
        }
    }

    private func block(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(body)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func bulletBlock(title: String, items: [String], tint: Color) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 5))
                            .foregroundStyle(tint)
                            .padding(.top, 6)
                        Text(item).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var parseFailedBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("JSON 파싱 실패 — 원문을 표시합니다")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
            ScrollView {
                Text(evaluation.rawOutput.isEmpty ? "(빈 응답)" : evaluation.rawOutput)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: 200)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.06)))
        }
    }
}

private struct DraftRow: View {
    let draft: FinalDraft
    let isSelected: Bool
    let isChecked: Bool
    let onTap: () -> Void
    let onToggleCheck: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            // Checkbox sits outside the row's main tap target so toggling
            // selection-for-export doesn't accidentally switch the viewed
            // draft.
            Toggle("", isOn: Binding(get: { isChecked }, set: { _ in onToggleCheck() }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .padding(.top, 6)

            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "doc.text")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        Text(draft.ideaTitle.isEmpty ? "(제목 없음)" : draft.ideaTitle)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 4) {
                        Text(draft.cliName)
                            .font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                            .foregroundStyle(Color.accentColor)
                        if let role = draft.roleName, !role.isEmpty {
                            Text(role)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(draft.updatedAt, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    onToggleCheck()
                } label: {
                    Label(isChecked ? "선택 해제" : "내보내기에 선택", systemImage: isChecked ? "checkmark.square" : "square")
                }
                Divider()
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("삭제", systemImage: "trash")
                }
            }
        }
    }
}
