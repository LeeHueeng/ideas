import Foundation

struct Project: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var announcement: Announcement
    var runs: [Run]
    var ideas: [Idea]
    var favoriteIdeaIDs: Set<UUID>
    var finalDraft: String?
    var notes: String

    static func new(name: String) -> Project {
        let now = Date()
        return Project(
            id: UUID(),
            name: name,
            createdAt: now,
            updatedAt: now,
            announcement: Announcement.empty(),
            runs: [],
            ideas: [],
            favoriteIdeaIDs: [],
            finalDraft: nil,
            notes: ""
        )
    }
}
