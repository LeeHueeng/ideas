import Foundation

/// A single, self-contained JSON archive of an *entire* project: the `Project`
/// struct plus every file in its on-disk directory — the grown wiki pages and
/// the raw sources (announcement, references, notes). One file is enough to
/// back up a project or move it to another machine and restore it fully.
///
/// On-disk layout that this captures (see `ProjectStore` / `WikiManager`):
///   <projectDir>/project.json   → represented by `Envelope.project`
///   <projectDir>/wiki/**        → `Envelope.files`
///   <projectDir>/raw/**         → `Envelope.files`
enum ProjectArchive {
    static let formatID = "ideas.project-archive"
    static let formatVersion = 1

    /// One captured file, relative to the project directory. Text files are
    /// stored as UTF-8 `text` for readable diffs; anything that isn't valid
    /// UTF-8 (PDFs, images) is stored as `base64`.
    struct FileEntry: Codable {
        var path: String
        var text: String?
        var base64: String?
    }

    struct Envelope: Codable {
        var format: String
        var version: Int
        var exportedAt: Date
        var project: Project
        var files: [FileEntry]
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Suggested save-panel filename, e.g. `대회 프로젝트.ideas.json`.
    static func suggestedFilename(for project: Project) -> String {
        let base = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(base.isEmpty ? "project" : base).ideas.json"
    }

    /// Encode a complete archive, pulling auxiliary files from `projectDirectory`.
    static func exportData(project: Project, projectDirectory: URL) throws -> Data {
        let env = Envelope(
            format: formatID,
            version: formatVersion,
            exportedAt: Date(),
            project: project,
            files: collectFiles(in: projectDirectory)
        )
        return try encoder.encode(env)
    }

    /// Decode an archive. Accepts the enveloped format *and* a bare
    /// `project.json` (so a raw project file can also be imported).
    static func decode(_ data: Data) throws -> (project: Project, files: [FileEntry]) {
        if let env = try? decoder.decode(Envelope.self, from: data), env.format == formatID {
            return (env.project, env.files)
        }
        let project = try decoder.decode(Project.self, from: data)
        return (project, [])
    }

    /// Write captured files back into a project directory, recreating the
    /// wiki/raw tree. Skips entries with traversal-y paths from untrusted files.
    static func writeFiles(_ files: [FileEntry], into projectDirectory: URL) {
        let fm = FileManager.default
        for entry in files {
            guard !entry.path.hasPrefix("/"),
                  !entry.path.split(separator: "/").contains("..") else { continue }
            let target = projectDirectory.appendingPathComponent(entry.path)
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let text = entry.text {
                try? text.write(to: target, atomically: true, encoding: .utf8)
            } else if let b64 = entry.base64, let data = Data(base64Encoded: b64) {
                try? data.write(to: target, options: .atomic)
            }
        }
    }

    // MARK: -

    private static func collectFiles(in dir: URL) -> [FileEntry] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let basePath = dir.standardizedFileURL.path
        var entries: [FileEntry] = []
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(basePath + "/") else { continue }
            let rel = String(full.dropFirst(basePath.count + 1))
            // project.json is carried by `Envelope.project`; don't duplicate it.
            if rel == "project.json" { continue }
            guard let data = try? Data(contentsOf: url) else { continue }
            if let text = String(data: data, encoding: .utf8) {
                entries.append(FileEntry(path: rel, text: text, base64: nil))
            } else {
                entries.append(FileEntry(path: rel, text: nil, base64: data.base64EncodedString()))
            }
        }
        return entries.sorted { $0.path < $1.path }
    }
}
