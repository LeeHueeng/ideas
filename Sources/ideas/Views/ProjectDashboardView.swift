import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum ProjectTab: String, CaseIterable, Identifiable {
    case announcement
    case run
    case ideas
    case mindmap
    case wiki
    case finalDraft

    var id: String { rawValue }

    /// Generic label — used by anywhere that doesn't know the project kind
    /// (e.g. operation banner targetTab). Most callers should use
    /// `label(for:)` instead so the user sees "메모" in helper mode.
    var label: String { label(for: .competition) }

    func label(for kind: ProjectKind) -> String {
        switch self {
        case .announcement:
            switch kind {
            case .competition: return "공고문"
            case .ideaHelper:  return "메모"
            case .validation:  return "기획서"
            }
        case .run:          return "실행"
        case .ideas:        return "아이디어"
        case .mindmap:      return "마인드맵"
        case .wiki:         return "위키"
        case .finalDraft:   return "최종 기획"
        }
    }

    var icon: String {
        switch self {
        case .announcement: return "doc.text"
        case .run: return "play.rectangle"
        case .ideas: return "lightbulb"
        case .mindmap: return "point.3.connected.trianglepath.dotted"
        case .wiki: return "books.vertical"
        case .finalDraft: return "text.book.closed"
        }
    }

    /// Both kinds share the full pipeline. The export step is folded into
    /// the 최종 기획 tab so we don't surface a redundant standalone tab.
    static func tabs(for kind: ProjectKind) -> [ProjectTab] {
        [.announcement, .run, .ideas, .mindmap, .wiki, .finalDraft]
    }
}

struct ProjectDashboardView: View {
    @EnvironmentObject var appState: AppState
    let projectID: UUID

    /// We pull the dashboard from AppState on every render. AppState retains
    /// the model for the project's lifetime, so any in-flight CLI tasks keep
    /// running even when the user navigates back to the home grid.
    private var dashboard: ProjectDashboardModel {
        let p = appState.projects.first(where: { $0.id == projectID })
            ?? Project.new(name: "Missing")
        return appState.dashboard(for: p)
    }

    var body: some View {
        DashboardContainer(dashboard: dashboard)
    }
}

/// Inner view that observes the dashboard. Pulling this out lets the parent
/// fetch the dashboard imperatively each render while still letting SwiftUI
/// react to @Published changes on the model.
private struct DashboardContainer: View {
    @ObservedObject var dashboard: ProjectDashboardModel

    var body: some View {
        VStack(spacing: 0) {
            ProjectToolbar(dashboard: dashboard)
            Divider()
            LLMActivityBanner(dashboard: dashboard)
            HStack(spacing: 0) {
                ProjectSidebar(dashboard: dashboard)
                Divider()
                ProjectContent(dashboard: dashboard)
            }
        }
        .environmentObject(dashboard)
        .animation(.easeInOut(duration: 0.25), value: dashboard.activeOperations)
    }
}

private struct ProjectToolbar: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var dashboard: ProjectDashboardModel
    @State private var showingRenameSheet = false
    @State private var exportError: String?

    /// Title shown in the toolbar. Use the announcement's competition name
    /// when available so the header matches what the user sees on the home
    /// grid; fall back to the manually-set project name otherwise.
    private var displayTitle: String {
        let a = dashboard.project.announcement.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? dashboard.project.name : a
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                appState.goHome()
            } label: {
                Image(systemName: "chevron.left")
            }
            .help("뒤로 — 실행 중인 CLI는 백그라운드에서 계속 돌아갑니다")

            VStack(alignment: .leading, spacing: 0) {
                Text(displayTitle)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                if displayTitle != dashboard.project.name {
                    Text(dashboard.project.name)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 360, alignment: .leading)

            Button {
                showingRenameSheet = true
            } label: {
                Label("이름 수정", systemImage: "pencil")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("프로젝트 이름 수정")

            Button {
                exportArchive()
            } label: {
                Label("내보내기", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("프로젝트 전체(아이디어·위키·원본)를 JSON 파일 하나로 저장")

            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .sheet(isPresented: $showingRenameSheet) {
            RenameProjectSheet(name: dashboard.project.name) { newName in
                dashboard.project.name = newName
                dashboard.persist()
            }
        }
        .alert("내보내기 실패", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
    }

    /// Encode the whole project to JSON and hand it to the system save panel.
    /// We use NSSavePanel directly (matching FinalDraftView) because stacking
    /// SwiftUI `.fileExporter` modifiers on one view is flaky on macOS.
    private func exportArchive() {
        let project = dashboard.project
        let data: Data
        do {
            data = try appState.exportArchiveData(for: project)
        } catch {
            exportError = "아카이브 생성 실패: \(error.localizedDescription)"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = ProjectArchive.suggestedFilename(for: project)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            exportError = "저장 실패: \(error.localizedDescription)"
        }
    }
}

/// Dedicated rename modal — users were missing the inline TextField rename
/// affordance, so an explicit button + sheet makes the action discoverable.
private struct RenameProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    let originalName: String
    let onSave: (String) -> Void
    @State private var name: String

    init(name: String, onSave: @escaping (String) -> Void) {
        self.originalName = name
        self._name = State(initialValue: name)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("프로젝트 이름 수정")
                .font(.title3.weight(.semibold))
            Text("이 이름은 홈 화면에 보조 라벨로 표시됩니다. 공고문 대회명이 있으면 그쪽이 메인 제목입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("프로젝트 이름", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            HStack {
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("저장") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 380)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed != originalName { onSave(trimmed) }
        dismiss()
    }
}

private struct ProjectSidebar: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(ProjectTab.tabs(for: dashboard.project.kind)) { tab in
                Button {
                    dashboard.tab = tab
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tab.icon).frame(width: 18)
                        Text(tab.label(for: dashboard.project.kind))
                        Spacer()
                        if hasActivity(in: tab) {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(dashboard.tab == tab ? Color.accentColor.opacity(0.18) : .clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(dashboard.tab == tab ? .primary : .secondary)
            }
            Spacer()
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .frame(width: 180)
        .background(Color.secondary.opacity(0.06))
    }

    private func hasActivity(in tab: ProjectTab) -> Bool {
        dashboard.activeOperations.contains { $0.targetTab == tab }
    }
}

private struct ProjectContent: View {
    @ObservedObject var dashboard: ProjectDashboardModel

    var body: some View {
        Group {
            switch dashboard.tab {
            case .announcement:
                AnnouncementView(dashboard: dashboard)
            case .run:
                RunPlanView(dashboard: dashboard)
            case .ideas:
                IdeasView(dashboard: dashboard)
            case .mindmap:
                MindmapView(dashboard: dashboard)
            case .wiki:
                WikiView(dashboard: dashboard)
            case .finalDraft:
                FinalDraftView(dashboard: dashboard)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
