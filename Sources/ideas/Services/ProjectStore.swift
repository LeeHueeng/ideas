import Foundation

final class ProjectStore {
    let rootURL: URL
    let projectsURL: URL
    let settingsURL: URL

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init(rootURL: URL? = nil) {
        let fm = FileManager.default
        let appSupport: URL
        if let custom = rootURL {
            appSupport = custom
        } else {
            let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
            appSupport = base.appendingPathComponent("ideas", isDirectory: true)
        }
        self.rootURL = appSupport
        self.projectsURL = appSupport.appendingPathComponent("projects", isDirectory: true)
        self.settingsURL = appSupport.appendingPathComponent("settings.json")

        try? fm.createDirectory(at: projectsURL, withIntermediateDirectories: true)
    }

    func loadProjects() -> [Project] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: projectsURL.path) else { return [] }
        var result: [Project] = []
        for name in names {
            let dir = projectsURL.appendingPathComponent(name, isDirectory: true)
            let file = dir.appendingPathComponent("project.json")
            if let data = try? Data(contentsOf: file),
               let project = try? decoder.decode(Project.self, from: data) {
                result.append(project)
            }
        }
        return result.sorted { $0.updatedAt > $1.updatedAt }
    }

    func directory(for project: Project) -> URL {
        projectsURL.appendingPathComponent(project.id.uuidString, isDirectory: true)
    }

    @discardableResult
    func save(project: Project) -> Bool {
        var p = project
        p.updatedAt = Date()
        let dir = directory(for: p)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("project.json")
        do {
            let data = try encoder.encode(p)
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func delete(project: Project) {
        let dir = directory(for: project)
        try? FileManager.default.removeItem(at: dir)
    }

    func saveAnnouncementSource(data: Data, filename: String, for project: Project) -> URL? {
        let dir = directory(for: project)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("announcement_\(filename)")
        do {
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }

    func saveText(_ text: String, filename: String, for project: Project) -> URL? {
        let dir = directory(for: project)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(filename)
        do {
            try text.write(to: target, atomically: true, encoding: .utf8)
            return target
        } catch {
            return nil
        }
    }

    func loadSettings() -> Data? {
        try? Data(contentsOf: settingsURL)
    }

    func writeSettings(data: Data) {
        try? data.write(to: settingsURL, options: .atomic)
    }
}
