import SwiftUI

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
                appState.createNewProject()
            } label: {
                Label("새 프로젝트", systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: [.command])
            .buttonStyle(.borderedProminent)
        }
        .padding(20)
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
            Button("새 프로젝트 만들기") {
                appState.createNewProject()
            }
            .buttonStyle(.borderedProminent)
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
    /// been imported or parsed yet.
    private var primaryTitle: String {
        let a = project.announcement.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? project.name : a
    }

    private var secondaryTitle: String? {
        let a = project.announcement.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? nil : project.name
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
                Label("\(project.ideas.count)", systemImage: "lightbulb")
                Label("\(project.runs.count)", systemImage: "play.circle")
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
