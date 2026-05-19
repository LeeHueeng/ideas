import Foundation

/// Top-level project type. Determines which set of tabs/views the dashboard
/// surfaces and which prompt path the CLI takes.
enum ProjectKind: String, Codable, Hashable {
    /// 대회 / 해커톤 / 공모전 — upload announcement, parallel idea CLIs,
    /// mindmap, wiki, final draft. The original flow.
    case competition

    /// "아이디어 도우미" — user jots rough notes; CLIs run on them and
    /// produce a structured 기획서. Same pipeline as 대회 with different
    /// prompt framing.
    case ideaHelper

    /// "기획서 검증" — user already has a written 기획서. CLIs propose
    /// additions/improvements (실행 → 아이디어), grow a wiki around it, and
    /// run judge evaluations against the original. Same pipeline,
    /// validation-framed prompts.
    case validation

    var displayName: String {
        switch self {
        case .competition: return "대회 / 공모전"
        case .ideaHelper:  return "아이디어 도우미"
        case .validation:  return "기획서 검증"
        }
    }
}

struct Project: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var announcement: Announcement
    var runs: [Run]
    var ideas: [Idea]
    var favoriteIdeaIDs: Set<UUID>
    /// Collection of generated 기획서 초안. The user can spawn many in parallel
    /// from selected ideas; each entry remembers its source. Older single-
    /// `finalDraft` projects on disk are migrated into a one-element list at
    /// decode time.
    var finalDrafts: [FinalDraft]
    var notes: String

    /// Decoded from JSON; missing key (older projects on disk) defaults to
    /// `.competition` so the existing flow keeps working.
    var kind: ProjectKind = .competition

    /// For `ideaHelper` projects: the user's rough memo that the CLI turns
    /// into a 기획서. `notes` is reused for free-form scratch; this is the
    /// canonical input.
    var helperInput: String = ""

    /// User-declared tech preferences for both competition + helper projects.
    /// Embedded into every AI prompt so the generated ideas/draft stay on
    /// the stack the user actually wants to use.
    var techStack: TechStack = TechStack()

    /// AI judge evaluations of `finalDrafts`. One entry per (draft × judge
    /// role × CLI) combination — the user can stack several judges per
    /// proposal to triangulate strengths and weaknesses.
    var draftEvaluations: [DraftEvaluation] = []

    /// Criteria names the judges score against. Defaults are seeded per
    /// project kind on first creation; user can edit later.
    var judgeCriteria: [String] = []

    /// Free-form direction the user wants every AI run to respect. Embedded
    /// into idea / combine / final-draft prompts as a "방향성·참고사항" block
    /// — typical content is "광고 서비스를 붙이고 싶어", "B2B 쪽 사용자
    /// 중심으로", "Swift로 구현 가능해야 함" 같은 사용자만 아는 맥락.
    var runNotes: String = ""

    enum CodingKeys: String, CodingKey {
        case id, name, createdAt, updatedAt, announcement, runs, ideas
        case favoriteIdeaIDs, finalDrafts, notes, kind, helperInput, techStack
        case draftEvaluations, judgeCriteria, runNotes
    }

    /// Legacy decode-only key — older project.json files stored a single
    /// `finalDraft` string. We migrate it into `finalDrafts` on read and
    /// never write it back.
    private enum LegacyKeys: String, CodingKey {
        case finalDraft
    }

    init(
        id: UUID,
        name: String,
        createdAt: Date,
        updatedAt: Date,
        announcement: Announcement,
        runs: [Run],
        ideas: [Idea],
        favoriteIdeaIDs: Set<UUID>,
        finalDrafts: [FinalDraft] = [],
        notes: String,
        kind: ProjectKind = .competition,
        helperInput: String = "",
        techStack: TechStack = TechStack(),
        draftEvaluations: [DraftEvaluation] = [],
        judgeCriteria: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.announcement = announcement
        self.runs = runs
        self.ideas = ideas
        self.favoriteIdeaIDs = favoriteIdeaIDs
        self.finalDrafts = finalDrafts
        self.notes = notes
        self.kind = kind
        self.helperInput = helperInput
        self.techStack = techStack
        self.draftEvaluations = draftEvaluations
        self.judgeCriteria = judgeCriteria ?? DraftJudgeCriteria.defaults(for: kind)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        announcement = try c.decode(Announcement.self, forKey: .announcement)
        runs = try c.decode([Run].self, forKey: .runs)
        ideas = try c.decode([Idea].self, forKey: .ideas)
        favoriteIdeaIDs = try c.decode(Set<UUID>.self, forKey: .favoriteIdeaIDs)
        notes = try c.decode(String.self, forKey: .notes)
        kind = try c.decodeIfPresent(ProjectKind.self, forKey: .kind) ?? .competition
        helperInput = try c.decodeIfPresent(String.self, forKey: .helperInput) ?? ""
        techStack = try c.decodeIfPresent(TechStack.self, forKey: .techStack) ?? TechStack()
        draftEvaluations = try c.decodeIfPresent([DraftEvaluation].self, forKey: .draftEvaluations) ?? []
        let decodedCriteria = try c.decodeIfPresent([String].self, forKey: .judgeCriteria) ?? []
        judgeCriteria = decodedCriteria.isEmpty ? DraftJudgeCriteria.defaults(for: kind) : decodedCriteria
        runNotes = try c.decodeIfPresent(String.self, forKey: .runNotes) ?? ""

        // Prefer the new list; fall back to the legacy singular field, wrap
        // its content in a one-element FinalDraft so the rest of the app
        // sees a uniform shape.
        if let list = try c.decodeIfPresent([FinalDraft].self, forKey: .finalDrafts), !list.isEmpty {
            finalDrafts = list
        } else {
            var legacy: String? = nil
            if let lc = try? decoder.container(keyedBy: LegacyKeys.self) {
                legacy = try? lc.decodeIfPresent(String.self, forKey: .finalDraft)
            }
            if let legacy, !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                finalDrafts = [FinalDraft(
                    ideaTitle: "(이전 초안)",
                    cliName: "—",
                    content: legacy
                )]
            } else {
                finalDrafts = []
            }
        }
    }

    /// Legacy helper kept for ExportService / view code that wants the most
    /// recent draft as a single string. Returns nil when the project has no
    /// drafts yet.
    var latestFinalDraft: FinalDraft? {
        finalDrafts.max(by: { $0.updatedAt < $1.updatedAt })
    }

    static func new(name: String, kind: ProjectKind = .competition) -> Project {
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
            finalDrafts: [],
            notes: "",
            kind: kind,
            helperInput: "",
            judgeCriteria: DraftJudgeCriteria.defaults(for: kind)
        )
    }

    func evaluations(for draftID: UUID) -> [DraftEvaluation] {
        draftEvaluations.filter { $0.draftID == draftID }
    }
}
