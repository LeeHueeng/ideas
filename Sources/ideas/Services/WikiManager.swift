import Foundation

/// Owns the on-disk layout of a project's wiki and raw-sources area, and indexes them.
/// Layout per project:
///   <projectDir>/raw/                  — read-only inputs (announcement, references, notes, chat logs)
///   <projectDir>/wiki/                 — Markdown pages the CLI generates and grows over time
///       index.md
///       ideas/*.md
///       keywords/*.md
///       criteria/*.md
///       comparisons/*.md
///       strategy/*.md
///       notes/*.md
final class WikiManager {
    let store: ProjectStore

    init(store: ProjectStore) {
        self.store = store
    }

    func projectRoot(for project: Project) -> URL { store.directory(for: project) }
    func rawDirectory(for project: Project) -> URL { projectRoot(for: project).appendingPathComponent("raw", isDirectory: true) }
    func wikiDirectory(for project: Project) -> URL { projectRoot(for: project).appendingPathComponent("wiki", isDirectory: true) }
    func referencesDirectory(for project: Project) -> URL { rawDirectory(for: project).appendingPathComponent("references", isDirectory: true) }
    func notesDirectory(for project: Project) -> URL { rawDirectory(for: project).appendingPathComponent("notes", isDirectory: true) }

    /// Make sure the project's wiki + raw layout exists. Idempotent.
    @discardableResult
    func ensureLayout(for project: Project) -> Bool {
        let fm = FileManager.default
        let root = projectRoot(for: project)
        let raw = rawDirectory(for: project)
        let wiki = wikiDirectory(for: project)
        let refs = referencesDirectory(for: project)
        let notes = notesDirectory(for: project)
        let dirs = [
            root, raw, refs, notes, wiki,
            wiki.appendingPathComponent("ideas"),
            wiki.appendingPathComponent("keywords"),
            wiki.appendingPathComponent("criteria"),
            wiki.appendingPathComponent("comparisons"),
            wiki.appendingPathComponent("strategy"),
            wiki.appendingPathComponent("notes")
        ]
        for d in dirs {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }

        // Seed an index.md if missing so the user has something to click into.
        let index = wiki.appendingPathComponent("index.md")
        if !fm.fileExists(atPath: index.path) {
            let seed = """
            # \(project.name)

            > 이 위키는 ideas 앱이 관리하는 Markdown 위키입니다.
            > 폴더 구조:
            > - `raw/` — 원본 공고문과 참고자료 (CLI는 읽기만)
            > - `wiki/ideas/` — 아이디어 페이지
            > - `wiki/keywords/` — 키워드 페이지
            > - `wiki/criteria/` — 심사 기준 페이지
            > - `wiki/comparisons/` — 비교표
            > - `wiki/strategy/` — 최종 제출 전략
            > - `wiki/notes/` — 사용자 메모

            아직 생성된 아이디어가 없습니다. "위키 부트스트랩"을 실행하세요.
            """
            try? seed.write(to: index, atomically: true, encoding: .utf8)
        }

        return true
    }

    /// Save the original announcement file under raw/.
    @discardableResult
    func ingestAnnouncementSource(data: Data, filename: String, for project: Project) -> URL? {
        ensureLayout(for: project)
        let raw = rawDirectory(for: project)
        let target = raw.appendingPathComponent("announcement_\(filename)")
        do {
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }

    /// Save extracted plain-text announcement so the CLI can read it without a PDF library.
    @discardableResult
    func writeAnnouncementText(_ text: String, for project: Project) -> URL? {
        ensureLayout(for: project)
        let raw = rawDirectory(for: project)
        let target = raw.appendingPathComponent("announcement.md")
        try? text.write(to: target, atomically: true, encoding: .utf8)
        return target
    }

    @discardableResult
    func addReference(data: Data, filename: String, for project: Project) -> URL? {
        ensureLayout(for: project)
        let target = referencesDirectory(for: project).appendingPathComponent(filename)
        do {
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }

    @discardableResult
    func writeNote(text: String, name: String, for project: Project) -> URL? {
        ensureLayout(for: project)
        let safe = sanitizeFilename(name)
        let target = notesDirectory(for: project).appendingPathComponent("\(safe).md")
        try? text.write(to: target, atomically: true, encoding: .utf8)
        return target
    }

    // MARK: - Indexing

    func snapshot(for project: Project) -> WikiSnapshot {
        ensureLayout(for: project)
        let fm = FileManager.default
        let wiki = wikiDirectory(for: project)
        var pages: [WikiPage] = []
        let sections = WikiSection.allCases
        for section in sections {
            let folder: URL = section == .index ? wiki : wiki.appendingPathComponent(section.folder, isDirectory: true)
            guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names {
                guard name.hasSuffix(".md") else { continue }
                let fileURL = folder.appendingPathComponent(name)
                // For index section, restrict to top-level files only (skip folders that happen to be there).
                if section == .index {
                    var isDir: ObjCBool = false
                    fm.fileExists(atPath: fileURL.path, isDirectory: &isDir)
                    if isDir.boolValue { continue }
                }
                let contents = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
                let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
                let modified = (attrs?[.modificationDate] as? Date) ?? Date()
                let title = firstHeading(in: contents) ?? (name as NSString).deletingPathExtension
                pages.append(WikiPage(
                    id: UUID(),
                    section: section,
                    filename: name,
                    title: title,
                    url: fileURL,
                    contents: contents,
                    updatedAt: modified
                ))
            }
        }
        pages.sort { lhs, rhs in
            if lhs.section != rhs.section { return lhs.section.rawValue < rhs.section.rawValue }
            return lhs.filename < rhs.filename
        }
        return WikiSnapshot(pages: pages, lastIndexedAt: Date())
    }

    /// Identify wiki files modified within the window. Useful for run reports.
    func filesChangedSince(_ since: Date, for project: Project) -> [String] {
        let fm = FileManager.default
        let wiki = wikiDirectory(for: project)
        guard let enumerator = fm.enumerator(at: wiki, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var changed: [String] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "md" else { continue }
            if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
               let date = values.contentModificationDate,
               date >= since {
                let relative = url.path.replacingOccurrences(of: projectRoot(for: project).path + "/", with: "")
                changed.append(relative)
            }
        }
        return changed.sorted()
    }

    // MARK: - Internals

    private func firstHeading(in text: String) -> String? {
        for raw in text.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("# ") {
                return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private func sanitizeFilename(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let cleaned = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let joined = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return joined.isEmpty ? UUID().uuidString : joined
    }
}
