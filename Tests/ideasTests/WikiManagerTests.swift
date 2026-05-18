import XCTest
@testable import ideas

final class WikiManagerTests: XCTestCase {
    func testEnsureLayoutAndSnapshot() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ideas-test-\(UUID().uuidString)")
        try? FileManager.default.removeItem(at: tempDir)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let store = ProjectStore(rootURL: tempDir)
        let wiki = WikiManager(store: store)
        var project = Project.new(name: "Test")
        project.announcement.title = "Test Competition"
        store.save(project: project)

        wiki.ensureLayout(for: project)
        let dir = wiki.wikiDirectory(for: project)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("index.md").path))

        // Add a hand-written page and ensure indexer picks it up.
        let pageURL = dir.appendingPathComponent("ideas").appendingPathComponent("001-foo.md")
        try "# Foo\n본문".write(to: pageURL, atomically: true, encoding: .utf8)

        let snapshot = wiki.snapshot(for: project)
        XCTAssertTrue(snapshot.pages(in: .ideas).contains(where: { $0.title == "Foo" }))

        try? FileManager.default.removeItem(at: tempDir)
    }
}
