import SwiftUI
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var projects: [Project] = []
    @Published var selectedProjectID: UUID?
    @Published var cliTools: [CLITool] = []
    @Published var roles: [Role] = Role.defaults
    @Published var route: Route = .home
    @Published var showCLISettings: Bool = false
    @Published var showNewProjectSheet: Bool = false

    let store: ProjectStore
    let cliRegistry: CLIRegistry

    /// Persistent dashboards keyed by project ID.
    ///
    /// We deliberately retain `ProjectDashboardModel` instances for the entire
    /// app lifetime (until the project is deleted or the app quits). Switching
    /// tabs or going back to the home view does **not** tear the dashboard
    /// down — any CLI tasks it kicked off (`await dashboard.executePlan()`,
    /// combine, draft, wiki) keep running because their `Task { … }` references
    /// the still-alive `dashboard`. When the user re-opens the project, the
    /// same dashboard is handed back and the user sees the in-flight runs.
    private var dashboards: [UUID: ProjectDashboardModel] = [:]

    enum Route: Hashable {
        case home
        case project(UUID)
    }

    init() {
        // Resolve the user's login-shell PATH off the main thread so that the
        // first CLI run doesn't trip on `env: node: No such file or directory`.
        UserEnvironment.warmUp()

        let store = ProjectStore()
        self.store = store
        self.cliRegistry = CLIRegistry(store: store)
        self.projects = store.loadProjects()
        self.cliTools = cliRegistry.loadTools()
        if cliTools.isEmpty {
            cliTools = cliRegistry.detectInstalledTools()
            cliRegistry.saveTools(cliTools)
        }
    }

    /// Creates and opens a project of the given kind. The home/toolbar code
    /// should pop up the kind picker first; pass the chosen kind here.
    func createNewProject(kind: ProjectKind = .competition) {
        let defaultName: String = {
            switch kind {
            case .competition: return "New Project"
            case .ideaHelper:  return "아이디어 메모"
            case .validation:  return "기획서 검증"
            }
        }()
        let project = Project.new(name: defaultName, kind: kind)
        projects.insert(project, at: 0)
        store.save(project: project)
        selectedProjectID = project.id
        route = .project(project.id)
    }

    func openProject(_ project: Project) {
        selectedProjectID = project.id
        route = .project(project.id)
    }

    func goHome() {
        route = .home
        selectedProjectID = nil
    }

    func openCLISettings() {
        showCLISettings = true
    }

    /// Look up an existing dashboard or create one. Created dashboards are
    /// retained by AppState so their running Tasks survive view re-mounting.
    func dashboard(for project: Project) -> ProjectDashboardModel {
        if let existing = dashboards[project.id] {
            return existing
        }
        let model = ProjectDashboardModel(project: project)
        model.bind(appState: self)
        dashboards[project.id] = model
        return model
    }

    /// Update the in-memory project list AND persist to disk synchronously.
    /// Use for one-shot saves; for hot-path UI changes prefer the dashboard's
    /// debounced `persist()`, which routes through `updateProjectInMemory`.
    func updateProject(_ project: Project) {
        updateProjectInMemory(project)
        store.save(project: project)
    }

    /// Update the in-memory project list only. Disk persistence is handled
    /// separately (typically off the main thread).
    func updateProjectInMemory(_ project: Project) {
        if let idx = projects.firstIndex(where: { $0.id == project.id }) {
            projects[idx] = project
        } else {
            projects.insert(project, at: 0)
        }
    }

    func deleteProject(_ project: Project) {
        projects.removeAll { $0.id == project.id }
        dashboards.removeValue(forKey: project.id)
        store.delete(project: project)
        if selectedProjectID == project.id {
            goHome()
        }
    }

    func saveCLITools() {
        cliRegistry.saveTools(cliTools)
    }

    // MARK: - Project archive (full export / import)

    /// Encode the whole project — `project.json` plus its wiki/raw files — into
    /// a single self-contained JSON archive the user can save anywhere.
    func exportArchiveData(for project: Project) throws -> Data {
        try ProjectArchive.exportData(
            project: project,
            projectDirectory: store.directory(for: project)
        )
    }

    /// Import a `.ideas.json` archive (or a bare `project.json`) as a new entry
    /// in the home grid. To avoid clobbering an existing project, an archive
    /// whose id is already present is given a fresh identity.
    @discardableResult
    func importProjectArchive(from url: URL) -> Result<Project, Error> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            var (project, files) = try ProjectArchive.decode(data)
            if projects.contains(where: { $0.id == project.id }) {
                project.id = UUID()
                project.name += " (가져옴)"
            }
            project.updatedAt = Date()
            let dir = store.directory(for: project)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            ProjectArchive.writeFiles(files, into: dir)
            store.save(project: project)
            updateProjectInMemory(project)
            return .success(project)
        } catch {
            return .failure(error)
        }
    }

    func currentProject() -> Project? {
        guard let id = selectedProjectID else { return nil }
        return projects.first(where: { $0.id == id })
    }

    /// Used by the home screen to surface "this project still has work
    /// running" badges even when the user is not inside the project tab.
    func hasActiveWork(for projectID: UUID) -> Bool {
        guard let d = dashboards[projectID] else { return false }
        if !d.activeOperations.isEmpty { return true }
        if d.orchestrator.activeRuns.contains(where: { $0.status == .running }) { return true }
        return false
    }
}
