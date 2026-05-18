import Foundation

struct IdeaScore: Codable, Hashable {
    var creativity: Int
    var feasibility: Int
    var impact: Int
    var fitToCriteria: Int

    static let zero = IdeaScore(creativity: 0, feasibility: 0, impact: 0, fitToCriteria: 0)

    var total: Int { creativity + feasibility + impact + fitToCriteria }
}

struct Idea: Identifiable, Codable, Hashable {
    var id: UUID
    var runID: UUID?
    var sourceCLI: String
    var sourceRole: String
    var title: String
    var oneLiner: String
    var problem: String
    var targetUser: String
    var solution: String
    var differentiation: String
    var implementation: String
    var requiredTech: [String]
    var keywords: [String]
    var score: IdeaScore
    var risks: [String]
    var nextSteps: [String]
    var tags: [String]
    var rawText: String
    var createdAt: Date
    var isCombined: Bool

    static func placeholder(cli: String, role: String) -> Idea {
        Idea(
            id: UUID(),
            runID: nil,
            sourceCLI: cli,
            sourceRole: role,
            title: "Untitled",
            oneLiner: "",
            problem: "",
            targetUser: "",
            solution: "",
            differentiation: "",
            implementation: "",
            requiredTech: [],
            keywords: [],
            score: .zero,
            risks: [],
            nextSteps: [],
            tags: [],
            rawText: "",
            createdAt: Date(),
            isCombined: false
        )
    }
}
