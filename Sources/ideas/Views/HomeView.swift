import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            HomeHeader()
            Divider()
            if appState.projects.isEmpty {
                EmptyHomeView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProjectGrid()
            }
        }
    }
}

private struct HomeHeader: View {
    @EnvironmentObject var appState: AppState
    @State private var showingImporter = false
    @State private var importError: String?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("ideas")
                    .font(.system(size: 22, weight: .semibold))
                Text("공고문 하나로 여러 AI CLI를 병렬 실행해 아이디어 위키를 키웁니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                appState.openCLISettings()
            } label: {
                Label("CLI 설정", systemImage: "terminal")
            }
            Button {
                showingImporter = true
            } label: {
                Label("불러오기", systemImage: "square.and.arrow.down")
            }
            .help("내보낸 프로젝트(.ideas.json)를 새 프로젝트로 가져옵니다")
            Button {
                appState.showNewProjectSheet = true
            } label: {
                Label("새 프로젝트", systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: [.command])
            // Custom style — `.borderedProminent` drops its fill when the
            // app is inactive, leaving a white label on a white background.
            .buttonStyle(PrimaryActionButtonStyle())
        }
        .padding(20)
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                switch appState.importProjectArchive(from: url) {
                case .success(let project): appState.openProject(project)
                case .failure(let error):   importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .alert("불러오기 실패", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }
}

private struct EmptyHomeView: View {
    @EnvironmentObject var appState: AppState
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lightbulb.max")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("아직 프로젝트가 없습니다")
                .font(.title2.weight(.medium))
            Text("공모전 공고문을 업로드해 첫 프로젝트를 시작하세요.")
                .foregroundStyle(.secondary)
            Button {
                appState.showNewProjectSheet = true
            } label: {
                Text("새 프로젝트 만들기")
            }
            .buttonStyle(PrimaryActionButtonStyle(horizontalPadding: 14, verticalPadding: 8))
            .padding(.top, 8)
        }
    }
}

private struct ProjectGrid: View {
    @EnvironmentObject var appState: AppState
    let columns: [GridItem] = [GridItem(.adaptive(minimum: 280, maximum: 320), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(appState.projects) { project in
                    ProjectCard(project: project)
                        .onTapGesture {
                            appState.openProject(project)
                        }
                }
            }
            .padding(20)
        }
    }
}

private struct ProjectCard: View {
    @EnvironmentObject var appState: AppState
    let project: Project

    /// Prefer the announcement's competition title (대회명) as the primary
    /// headline — it is what the user actually recognises the project by.
    /// Fall back to the user-set project name only when no announcement has
    /// been imported or parsed yet. Helper projects don't have an
    /// announcement, so they always show the user-set name.
    private var primaryTitle: String {
        // Only competition pulls the announcement title up — helper and
        // validation projects don't have a parsed 대회명, just user-given names.
        if project.kind != .competition { return project.name }
        let a = project.announcement.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? project.name : a
    }

    private var secondaryTitle: String? {
        if project.kind != .competition { return nil }
        let a = project.announcement.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? nil : project.name
    }

    private var kindBadge: (label: String, icon: String, color: Color) {
        switch project.kind {
        case .competition: return ("대회", "trophy.fill", .orange)
        case .ideaHelper:  return ("도우미", "sparkles", .purple)
        case .validation:  return ("검증", "checkmark.shield.fill", .blue)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(primaryTitle)
                        .font(.headline)
                        .lineLimit(2)
                    if let secondary = secondaryTitle {
                        Text(secondary)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if appState.hasActiveWork(for: project.id) {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.small)
                        Text("실행중")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                }
                Menu {
                    Button("열기") { appState.openProject(project) }
                    Divider()
                    Button(role: .destructive) {
                        appState.deleteProject(project)
                    } label: {
                        Text("삭제")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 28)
            }
            HStack(spacing: 12) {
                let badge = kindBadge
                HStack(spacing: 4) {
                    Image(systemName: badge.icon).font(.caption2)
                    Text(badge.label).font(.caption2.weight(.medium))
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(badge.color.opacity(0.15)))
                .foregroundStyle(badge.color)

                if project.kind == .competition {
                    Label("\(project.ideas.count)", systemImage: "lightbulb")
                    Label("\(project.runs.count)", systemImage: "play.circle")
                } else {
                    Label(
                        project.finalDrafts.isEmpty
                            ? "초안 없음"
                            : "초안 \(project.finalDrafts.count)개",
                        systemImage: "doc.text"
                    )
                }
                Spacer()
                Text(project.updatedAt, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}
