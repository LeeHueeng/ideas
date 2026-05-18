import SwiftUI

struct FinalDraftView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @State private var generating = false
    @State private var showingPicker = false
    @State private var pendingIdea: Idea?
    @State private var renderMarkdown = true

    private var favorites: [Idea] {
        dashboard.project.ideas.filter { dashboard.project.favoriteIdeaIDs.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if renderMarkdown {
                ScrollView {
                    MarkdownView(text: dashboard.project.finalDraft ?? "")
                        .padding(16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TextEditor(text: Binding(
                    get: { dashboard.project.finalDraft ?? "" },
                    set: { dashboard.project.finalDraft = $0.isEmpty ? nil : $0 }
                ))
                .font(.system(.body, design: .monospaced))
                .padding(12)
            }
        }
        .sheet(isPresented: $showingPicker) {
            if let idea = pendingIdea {
                CLIPickerSheet(
                    title: "최종 기획 초안 생성",
                    subtitle: "선택한 \"\(idea.title)\" 아이디어로 제출용 기획서를 만듭니다.",
                    confirmLabel: "초안 생성"
                ) { tool, _ in
                    generating = true
                    Task {
                        await dashboard.generateFinalDraft(for: idea, tool: tool)
                        generating = false
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("최종 기획 초안").font(.title2.weight(.semibold))
                Text("즐겨찾기한 아이디어를 골라 사용할 LLM을 선택하면 초안이 생성됩니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if generating {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    Text("생성 중…").font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("", selection: $renderMarkdown) {
                Image(systemName: "doc.richtext").tag(true)
                Image(systemName: "chevron.left.forwardslash.chevron.right").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(width: 90)
            .help(renderMarkdown ? "원문/편집 보기" : "렌더링 보기")
            Menu {
                if favorites.isEmpty {
                    Text("아이디어 탭에서 별표를 눌러 즐겨찾기에 추가하세요.")
                } else {
                    ForEach(favorites) { idea in
                        Button(idea.title.isEmpty ? "(제목 없음)" : idea.title) {
                            pendingIdea = idea
                            showingPicker = true
                        }
                    }
                }
            } label: {
                Label("초안 만들기…", systemImage: "wand.and.rays")
            }
            .disabled(favorites.isEmpty || generating)
        }
        .padding(16)
    }
}
