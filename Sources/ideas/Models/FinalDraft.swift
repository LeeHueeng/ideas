import Foundation

/// A single generated 기획서 (final proposal draft). Multiple can live in a
/// project — typically one per source idea, plus any manual rewrites.
struct FinalDraft: Identifiable, Codable, Hashable {
    var id: UUID
    /// The Idea this draft was generated from. `nil` for free-form drafts
    /// (helper-mode without picking an idea, or legacy migration entries).
    var ideaID: UUID?
    /// Display title — denormalised from the source idea at creation time so
    /// the list keeps a stable label even if the idea is later renamed or
    /// deleted.
    var ideaTitle: String
    var cliName: String
    var roleName: String?
    /// Markdown body.
    var content: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        ideaID: UUID? = nil,
        ideaTitle: String,
        cliName: String,
        roleName: String? = nil,
        content: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.ideaID = ideaID
        self.ideaTitle = ideaTitle
        self.cliName = cliName
        self.roleName = roleName
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
