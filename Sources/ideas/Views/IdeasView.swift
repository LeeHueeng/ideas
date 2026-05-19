import SwiftUI

struct IdeasView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @State private var selectedID: UUID?
    @State private var selection = Set<UUID>()
    @State private var query: String = ""
    @State private var onlyFavorites = false
    @State private var showingCombineSheet = false
    @State private var confirmingBulkDelete = false
    @State private var showingBulkDraftPicker = false

    var body: some View {
        Group {
            if dashboard.project.ideas.isEmpty {
                EmptyState()
            } else {
                HSplitView {
                    list
                    detail
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: dashboard.project.ideas) { _, ideas in
            // Auto-select the first idea once results arrive.
            if selectedID == nil, let first = ideas.first {
                selectedID = first.id
            }
        }
        .onChange(of: dashboard.pendingIdeaSelection) { _, newValue in
            // External jump (e.g. mindmap → idea). Clear filters that would
            // hide the target so the requested card is actually selectable.
            guard let target = newValue else { return }
            if dashboard.project.ideas.contains(where: { $0.id == target }) {
                query = ""
                if onlyFavorites && !dashboard.project.favoriteIdeaIDs.contains(target) {
                    onlyFavorites = false
                }
                selectedID = target
            }
            dashboard.pendingIdeaSelection = nil
        }
        .onAppear {
            // Handle a jump request fired while we were unmounted.
            if let target = dashboard.pendingIdeaSelection,
               dashboard.project.ideas.contains(where: { $0.id == target }) {
                query = ""
                if onlyFavorites && !dashboard.project.favoriteIdeaIDs.contains(target) {
                    onlyFavorites = false
                }
                selectedID = target
                dashboard.pendingIdeaSelection = nil
            }
        }
        .sheet(isPresented: $showingCombineSheet) {
            CombineSheet(
                dashboard: dashboard,
                ideas: filteredIdeas.filter { selection.contains($0.id) },
                onLaunched: {
                    selection.removeAll()
                }
            )
        }
        .sheet(isPresented: $showingBulkDraftPicker) {
            CLIPickerSheet(
                title: "선택한 \(selection.count)개 아이디어의 초안 병렬 생성",
                subtitle: "선택한 CLI 한 번으로 N개의 기획서를 동시에 만들어 최종 초안 탭에 쌓아둡니다. 진행 상황은 상단 LLM 배너에서 볼 수 있어요.",
                confirmLabel: "병렬 생성"
            ) { tool, _ in
                let snapshot = filteredIdeas.filter { selection.contains($0.id) }
                selection.removeAll()
                dashboard.tab = .finalDraft
                Task {
                    await dashboard.generateFinalDraftsParallel(for: snapshot, tool: tool)
                }
            }
        }
        .confirmationDialog(
            "선택한 \(selection.count)개의 아이디어를 삭제하시겠습니까?",
            isPresented: $confirmingBulkDelete,
            titleVisibility: .visible
        ) {
            Button("\(selection.count)개 삭제", role: .destructive) {
                let ids = selection
                if let id = selectedID, ids.contains(id) {
                    selectedID = nil
                }
                dashboard.deleteIdeas(ids)
                selection.removeAll()
            }
            Button("취소", role: .cancel) { }
        } message: {
            Text("이 작업은 되돌릴 수 없습니다.")
        }
    }

    private var isAllFilteredSelected: Bool {
        !filteredIdeas.isEmpty && filteredIdeas.allSatisfy { selection.contains($0.id) }
    }

    private var filteredIdeas: [Idea] {
        var result = dashboard.project.ideas
        if onlyFavorites {
            result = result.filter { dashboard.project.favoriteIdeaIDs.contains($0.id) }
        }
        if !query.isEmpty {
            let q = query.lowercased()
            result = result.filter {
                $0.title.lowercased().contains(q) ||
                $0.oneLiner.lowercased().contains(q) ||
                $0.keywords.contains(where: { $0.lowercased().contains(q) }) ||
                $0.rawText.lowercased().contains(q)
            }
        }
        return result
    }

    private var list: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("아이디어 검색", text: $query)
                        .textFieldStyle(.plain)
                    Toggle(isOn: $onlyFavorites) {
                        Image(systemName: onlyFavorites ? "star.fill" : "star")
                            .foregroundStyle(onlyFavorites ? .yellow : .secondary)
                    }
                    .toggleStyle(.button)
                    .help("즐겨찾기만 보기")
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))

                HStack {
                    Text("\(filteredIdeas.count)개 / 전체 \(dashboard.project.ideas.count)개")
                        .font(.caption).foregroundStyle(.secondary)
                    if !selection.isEmpty {
                        Text("· \(selection.count) 선택됨")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    if isAllFilteredSelected {
                        Button("전체 해제") { selection.removeAll() }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    } else {
                        Button("전체 선택") {
                            selection.formUnion(filteredIdeas.map { $0.id })
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .disabled(filteredIdeas.isEmpty)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        confirmingBulkDelete = true
                    } label: {
                        Label("삭제 \(selection.count)", systemImage: "trash")
                    }
                    .disabled(selection.isEmpty)
                    Button {
                        showingBulkDraftPicker = true
                    } label: {
                        Label("초안 \(selection.count)개 생성", systemImage: "text.book.closed")
                    }
                    .disabled(selection.isEmpty)
                    .help("선택한 아이디어마다 기획서 초안을 병렬로 만듭니다.")
                    Button {
                        showingCombineSheet = true
                    } label: {
                        Label("선택 \(selection.count)개 조합", systemImage: "wand.and.stars")
                    }
                    .disabled(selection.count < 2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(filteredIdeas) { idea in
                        IdeaCard(
                            idea: idea,
                            isFavorite: dashboard.project.favoriteIdeaIDs.contains(idea.id),
                            isSelected: selectedID == idea.id,
                            isChecked: selection.contains(idea.id),
                            onTap: { selectedID = idea.id },
                            onToggleCheck: {
                                if selection.contains(idea.id) {
                                    selection.remove(idea.id)
                                } else {
                                    selection.insert(idea.id)
                                }
                            },
                            onToggleFavorite: { dashboard.toggleFavorite(idea) },
                            onDelete: {
                                if selectedID == idea.id { selectedID = nil }
                                dashboard.deleteIdea(idea)
                            }
                        )
                    }
                }
                .padding(14)
            }
        }
        .frame(minWidth: 420, idealWidth: 480)
        .background(Color.secondary.opacity(0.04))
    }

    private var detail: some View {
        Group {
            if let id = selectedID, let idea = filteredIdeas.first(where: { $0.id == id }) {
                IdeaDetailView(dashboard: dashboard, idea: idea)
                    .id(idea.id)
            } else if let first = filteredIdeas.first {
                IdeaDetailView(dashboard: dashboard, idea: first)
                    .id(first.id)
            } else {
                ContentUnavailableView("아이디어를 선택하세요", systemImage: "lightbulb")
            }
        }
        .frame(minWidth: 420)
    }
}

private struct EmptyState: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lightbulb.slash")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("아직 생성된 아이디어가 없습니다")
                .font(.title3.weight(.semibold))
            Text("실행 탭에서 CLI×역할을 선택하고 ▶ 실행을 누르면\n결과가 여기에 카드로 누적됩니다.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

private struct IdeaCard: View {
    let idea: Idea
    let isFavorite: Bool
    let isSelected: Bool
    let isChecked: Bool
    let onTap: () -> Void
    let onToggleCheck: () -> Void
    let onToggleFavorite: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Toggle("", isOn: Binding(get: { isChecked }, set: { _ in onToggleCheck() }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayTitle)
                        .font(.headline)
                        .lineLimit(2)
                    if !idea.oneLiner.isEmpty {
                        Text(idea.oneLiner)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    } else if !idea.problem.isEmpty {
                        Text(idea.problem)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    } else if !idea.rawText.isEmpty {
                        Text(rawPreview)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(3)
                    }
                }
                Spacer()
                Button { onToggleFavorite() } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .foregroundStyle(isFavorite ? .yellow : .secondary)
                }
                .buttonStyle(.borderless)
            }

            if !idea.keywords.isEmpty {
                FlowHStack(spacing: 4) {
                    ForEach(idea.keywords.prefix(8), id: \.self) { kw in
                        Text(kw)
                            .font(.caption2)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                }
            }

            HStack(spacing: 8) {
                Tag(text: idea.sourceCLI)
                Tag(text: idea.sourceRole, tint: .accentColor)
                if idea.isCombined { Tag(text: "조합", tint: .purple) }
                if isParsingFailed { Tag(text: "파싱 실패", tint: .orange) }
                Spacer()
                ScoreBar(score: idea.score)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .contextMenu {
            Button("열기") { onTap() }
            Button(isFavorite ? "즐겨찾기 해제" : "즐겨찾기") { onToggleFavorite() }
            Divider()
            Button("삭제", role: .destructive) { onDelete() }
        }
    }

    private var displayTitle: String {
        idea.title.isEmpty ? "(제목 없음)" : idea.title
    }

    private var isParsingFailed: Bool {
        idea.title.contains("파싱 실패") || (idea.title.isEmpty && !idea.rawText.isEmpty)
    }

    private var rawPreview: String {
        let trimmed = idea.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(160))
    }
}

private struct Tag: View {
    let text: String
    var tint: Color = .secondary
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.15)))
            .foregroundStyle(tint)
    }
}

private struct ScoreBar: View {
    let score: IdeaScore
    var body: some View {
        HStack(spacing: 3) {
            scoreDot("창", score.creativity, .pink)
            scoreDot("실", score.feasibility, .blue)
            scoreDot("임", score.impact, .green)
            scoreDot("적", score.fitToCriteria, .orange)
        }
        .font(.caption2)
    }
    private func scoreDot(_ label: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 2) {
            Text(label).foregroundStyle(.secondary)
            Text("\(value)").bold().foregroundStyle(color)
        }
        .padding(.horizontal, 4).padding(.vertical, 1)
        .background(Capsule().fill(color.opacity(0.10)))
    }
}

private struct IdeaDetailView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @State var idea: Idea
    @State private var rawExpanded: Bool = false
    @State private var generatingDraft: Bool = false
    @State private var showingDraftPicker: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if isMostlyEmpty {
                    parsingWarning
                }
                fieldGroup("한 줄 설명", $idea.oneLiner)
                fieldGroup("문제", $idea.problem)
                fieldGroup("대상 사용자", $idea.targetUser)
                fieldGroup("해결 방식", $idea.solution)
                fieldGroup("차별성", $idea.differentiation)
                fieldGroup("구현 방법", $idea.implementation)
                listGroup("필요 기술", $idea.requiredTech)
                listGroup("키워드", $idea.keywords)
                listGroup("리스크", $idea.risks)
                listGroup("다음 단계", $idea.nextSteps)
                scoreSection
                rawSection
            }
            .padding(18)
        }
        .onChange(of: idea) { _, newValue in
            dashboard.updateIdea(newValue)
        }
        .onAppear {
            rawExpanded = isMostlyEmpty
        }
    }

    private var isMostlyEmpty: Bool {
        let filled = [idea.oneLiner, idea.problem, idea.solution, idea.differentiation, idea.implementation]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .count
        return filled <= 1
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("제목", text: $idea.title)
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
            HStack {
                Text("출처: \(idea.sourceCLI) · \(idea.sourceRole)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    showingDraftPicker = true
                } label: {
                    if generatingDraft {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.small)
                            Text("초안 생성 중…")
                        }
                    } else {
                        Label("최종 초안으로", systemImage: "text.book.closed")
                    }
                }
                .disabled(generatingDraft)
                .buttonStyle(PrimaryActionButtonStyle())
                .sheet(isPresented: $showingDraftPicker) {
                    CLIPickerSheet(
                        title: "최종 기획 초안 생성",
                        subtitle: "선택한 아이디어를 바탕으로 제출용 기획서 초안을 만듭니다. 어떤 CLI/모델을 쓸지 고르세요.",
                        confirmLabel: "초안 생성"
                    ) { tool, _ in
                        generatingDraft = true
                        Task {
                            await dashboard.generateFinalDraft(for: idea, tool: tool)
                            generatingDraft = false
                            dashboard.tab = .finalDraft
                        }
                    }
                }
            }
        }
    }

    private var parsingWarning: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("CLI 응답이 JSON으로 파싱되지 않았습니다.")
                    .font(.subheadline.weight(.medium))
                Text("아래 \"원문\" 섹션에서 CLI가 실제로 뱉은 출력을 확인하세요.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }

    private func fieldGroup(_ title: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            TextEditor(text: value)
                .frame(minHeight: 60)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.secondary.opacity(0.06))
                )
            if value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("(비어 있음 — CLI가 이 필드를 채우지 않았습니다)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func listGroup(_ title: String, _ items: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            FlowHStack(spacing: 4) {
                ForEach(items.wrappedValue, id: \.self) { item in
                    Text(item)
                        .font(.caption)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                }
            }
            if items.wrappedValue.isEmpty {
                Text("(없음)").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var scoreSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("점수").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                scoreStepper("창의성", $idea.score.creativity)
                scoreStepper("실현", $idea.score.feasibility)
                scoreStepper("임팩트", $idea.score.impact)
                scoreStepper("기준 적합", $idea.score.fitToCriteria)
            }
        }
    }

    private func scoreStepper(_ label: String, _ value: Binding<Int>) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Stepper(value: value, in: 0...5) {
                Text("\(value.wrappedValue)").font(.title3.monospacedDigit())
            }
            .labelsHidden()
        }
    }

    private var rawSection: some View {
        DisclosureGroup(isExpanded: $rawExpanded) {
            ScrollView {
                Text(idea.rawText.isEmpty ? "(없음)" : idea.rawText)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 200, maxHeight: 480)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.06)))
        } label: {
            HStack {
                Text("원문 출력 (raw)").font(.caption.weight(.medium))
                Text("· \(idea.rawText.count) bytes")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CombineSheet: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var appState: AppState
    @ObservedObject var dashboard: ProjectDashboardModel

    let ideas: [Idea]
    let onLaunched: () -> Void

    @State private var selectedToolID: UUID?
    /// `nil` slot means "no role override — use the default combine prompt".
    @State private var selectedRoleID: UUID?

    private let noRoleSentinel = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ideaPreview
            Divider()
            pickers
            footer
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 520)
        .onAppear {
            if selectedToolID == nil {
                selectedToolID = appState.cliTools.first(where: { $0.isEnabled })?.id
                    ?? appState.cliTools.first?.id
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("선택한 \(ideas.count)개의 아이디어 조합")
                .font(.title3.weight(.semibold))
            Text("LLM이 강점·키워드를 통합해 새 콘셉트를 만듭니다. 결과는 즐겨찾기로 추가됩니다.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var ideaPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(ideas.prefix(6)) { idea in
                HStack(spacing: 6) {
                    Image(systemName: "circle.fill").font(.system(size: 4)).foregroundStyle(.tertiary)
                    Text(idea.title.isEmpty ? "(제목 없음)" : idea.title)
                        .font(.caption).lineLimit(1)
                    Spacer()
                    Text(idea.sourceCLI)
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if ideas.count > 6 {
                Text("…외 \(ideas.count - 6)개")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
    }

    private var pickers: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CLI").frame(width: 60, alignment: .leading).font(.subheadline)
                Picker("", selection: Binding(
                    get: { selectedToolID ?? UUID() },
                    set: { selectedToolID = $0 }
                )) {
                    ForEach(appState.cliTools) { tool in
                        HStack {
                            Image(systemName: tool.detected ? "checkmark.seal" : "questionmark.circle")
                            Text(tool.name)
                            if let model = tool.model, !model.isEmpty {
                                Text("· \(model)").foregroundStyle(.secondary)
                            }
                        }
                        .tag(tool.id)
                    }
                }
                .labelsHidden()
            }

            HStack(alignment: .top) {
                Text("관점").frame(width: 60, alignment: .leading).font(.subheadline)
                VStack(alignment: .leading, spacing: 4) {
                    Picker("", selection: Binding(
                        get: { selectedRoleID ?? noRoleSentinel },
                        set: { selectedRoleID = ($0 == noRoleSentinel) ? nil : $0 }
                    )) {
                        Text("(없음 — 기본 합성)").tag(noRoleSentinel)
                        Divider()
                        ForEach(appState.roles) { role in
                            Text(role.name).tag(role.id)
                        }
                    }
                    .labelsHidden()

                    if let id = selectedRoleID,
                       let role = appState.roles.first(where: { $0.id == id }) {
                        Text(role.instruction)
                            .font(.caption2).foregroundStyle(.tertiary)
                            .lineLimit(3)
                    } else {
                        Text("관점을 따로 지정하지 않으면 두 아이디어의 강점을 균형 있게 합성합니다.")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("취소") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button {
                runCombine()
            } label: {
                Label("조합 실행", systemImage: "wand.and.stars")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .disabled(selectedToolID == nil || ideas.count < 2)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func runCombine() {
        guard let toolID = selectedToolID,
              let tool = appState.cliTools.first(where: { $0.id == toolID }) else { return }
        let role = appState.roles.first(where: { $0.id == selectedRoleID })
        let snapshot = ideas
        // Fire-and-forget: dismiss immediately, run in background. The user
        // can watch the status banner and the new card will appear at the top
        // of the Ideas list when done.
        Task {
            await dashboard.combineIdeas(snapshot, tool: tool, role: role)
        }
        onLaunched()
        dismiss()
    }
}

struct FlowHStack: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
