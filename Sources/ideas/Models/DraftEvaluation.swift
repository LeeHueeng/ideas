import Foundation

/// Per-criterion score from one AI "judge". `score` is 1-5 to match the
/// existing IdeaScore scale; `reason` is a one-sentence justification.
struct DraftScore: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var criterion: String
    var score: Int
    var reason: String

    enum CodingKeys: String, CodingKey {
        case id, criterion, score, reason
    }

    init(criterion: String, score: Int, reason: String = "") {
        self.criterion = criterion
        self.score = score
        self.reason = reason
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        criterion = try c.decode(String.self, forKey: .criterion)
        score = try c.decode(Int.self, forKey: .score)
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
    }
}

/// One judge's evaluation of one FinalDraft. Multiple evaluations stack up
/// per draft — each role + CLI combination produces its own entry, like
/// having multiple심사위원 reviewing the same proposal.
struct DraftEvaluation: Identifiable, Codable, Hashable {
    var id: UUID
    var draftID: UUID
    /// Display name of the judge perspective (Role.name).
    var judgeRoleName: String
    var cliName: String
    var scores: [DraftScore]
    /// One-paragraph overall verdict.
    var commentary: String
    var strengths: [String]
    var weaknesses: [String]
    var suggestions: [String]
    /// Raw stdout — kept for debugging when parsing partially fails so the
    /// user can still read the qualitative content.
    var rawOutput: String
    /// True when the JSON parser couldn't unpack the response and we fell
    /// back to dumping the raw text.
    var parseFailed: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        draftID: UUID,
        judgeRoleName: String,
        cliName: String,
        scores: [DraftScore] = [],
        commentary: String = "",
        strengths: [String] = [],
        weaknesses: [String] = [],
        suggestions: [String] = [],
        rawOutput: String = "",
        parseFailed: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.draftID = draftID
        self.judgeRoleName = judgeRoleName
        self.cliName = cliName
        self.scores = scores
        self.commentary = commentary
        self.strengths = strengths
        self.weaknesses = weaknesses
        self.suggestions = suggestions
        self.rawOutput = rawOutput
        self.parseFailed = parseFailed
        self.createdAt = createdAt
    }

    /// Simple arithmetic mean of this evaluation's scores. Returns nil when
    /// no scores were parsed.
    var averageScore: Double? {
        guard !scores.isEmpty else { return nil }
        let total = scores.reduce(0) { $0 + $1.score }
        return Double(total) / Double(scores.count)
    }
}

/// Default criteria sets per project kind. Users can later edit the list
/// per project; this is just what we pre-fill.
enum DraftJudgeCriteria {
    static let competitionDefault: [String] = [
        "창의성", "실현 가능성", "임팩트", "차별성", "기준 적합도", "완성도"
    ]
    static let helperDefault: [String] = [
        "창의성", "실현 가능성", "임팩트", "차별성", "메모 정합성", "완성도"
    ]
    /// 기획서 검증은 이미 작성된 문서를 평가하므로 "논리 일관성"과
    /// "근거 충분성" 같은 항목이 추가된다.
    static let validationDefault: [String] = [
        "창의성", "실현 가능성", "임팩트", "차별성", "논리 일관성", "근거 충분성", "완성도"
    ]

    static func defaults(for kind: ProjectKind) -> [String] {
        switch kind {
        case .competition: return competitionDefault
        case .ideaHelper:  return helperDefault
        case .validation:  return validationDefault
        }
    }
}
