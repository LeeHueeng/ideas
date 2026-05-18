import Foundation

/// Page categories inside a project wiki.
enum WikiSection: String, Codable, CaseIterable, Identifiable, Hashable {
    case index
    case ideas
    case keywords
    case criteria
    case comparisons
    case strategy
    case notes

    var id: String { rawValue }

    var folder: String {
        switch self {
        case .index: return "."
        case .ideas: return "ideas"
        case .keywords: return "keywords"
        case .criteria: return "criteria"
        case .comparisons: return "comparisons"
        case .strategy: return "strategy"
        case .notes: return "notes"
        }
    }

    var displayName: String {
        switch self {
        case .index: return "Index"
        case .ideas: return "Ideas"
        case .keywords: return "Keywords"
        case .criteria: return "Criteria"
        case .comparisons: return "Comparisons"
        case .strategy: return "Strategy"
        case .notes: return "Notes"
        }
    }
}

struct WikiPage: Identifiable, Hashable {
    let id: UUID
    var section: WikiSection
    var filename: String
    var title: String
    var url: URL
    var contents: String
    var updatedAt: Date

    var relativePath: String {
        section == .index ? filename : "\(section.folder)/\(filename)"
    }
}

struct WikiSnapshot: Hashable {
    var pages: [WikiPage]
    var lastIndexedAt: Date

    func pages(in section: WikiSection) -> [WikiPage] {
        pages.filter { $0.section == section }
    }

    static let empty = WikiSnapshot(pages: [], lastIndexedAt: .distantPast)
}

/// What kind of wiki update we want to dispatch to a CLI.
enum WikiTaskKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case bootstrap          // first-time scaffold from raw sources
    case expandIdeas        // generate additional idea pages
    case linkKeywords       // build / update keyword pages
    case mapCriteria        // build / update criteria pages
    case compare            // generate comparison tables
    case strategy           // final submission strategy
    case freeform           // user-supplied prompt

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bootstrap: return "위키 부트스트랩"
        case .expandIdeas: return "아이디어 페이지 확장"
        case .linkKeywords: return "키워드 페이지 정리"
        case .mapCriteria: return "심사 기준 매핑"
        case .compare: return "비교표 생성"
        case .strategy: return "최종 전략 문서"
        case .freeform: return "자유 작업"
        }
    }

    var defaultBriefing: String {
        switch self {
        case .bootstrap:
            return "공고문과 참고자료를 읽고 위키 전체 구조를 처음부터 만든다. index.md, ideas/, keywords/, criteria/, strategy/ 폴더를 채운다."
        case .expandIdeas:
            return "현재 위키에 부족한 아이디어 페이지를 추가로 만든다. 새 아이디어는 ideas/ 하위에 한 파일씩 만든다."
        case .linkKeywords:
            return "ideas/ 페이지를 읽고 핵심 키워드를 keywords/ 하위 페이지로 정리한다. 이미 있는 키워드 페이지는 항목을 추가만 한다."
        case .mapCriteria:
            return "심사 기준별로 criteria/ 페이지를 만들고, 각 기준에 잘 맞는 아이디어 링크를 추가한다."
        case .compare:
            return "선택된 아이디어들을 한 표로 묶은 comparisons/ 페이지를 만든다."
        case .strategy:
            return "현재까지의 위키를 종합해 strategy/final.md 에 제출 전략 초안을 작성한다."
        case .freeform:
            return "사용자가 입력한 자유 지시를 따른다."
        }
    }

    var iconName: String {
        switch self {
        case .bootstrap: return "square.stack.3d.up.fill"
        case .expandIdeas: return "lightbulb.max"
        case .linkKeywords: return "tag"
        case .mapCriteria: return "checklist"
        case .compare: return "tablecells"
        case .strategy: return "flag.checkered"
        case .freeform: return "pencil.and.outline"
        }
    }

    /// Long-form explanation surfaced in the help popover. Tells the user what
    /// gets created on disk and when they would pick this task.
    var detailedExplanation: String {
        switch self {
        case .bootstrap:
            return """
            첫 실행 시 한 번 돌리는 작업입니다. CLI가 공고문(raw/announcement.md) + 참고자료를 모두 읽고 위키 폴더 구조를 만들어줍니다.

            만들어지는 것:
            • wiki/index.md — 프로젝트 표지
            • wiki/ideas/, wiki/keywords/, wiki/criteria/, wiki/strategy/ 골격
            • 초기 후보 아이디어 한두 개

            언제 쓰나요? 새 프로젝트에서 처음 한 번. 이미 위키가 있으면 덮어쓰지 않고 비어있는 곳만 채웁니다.
            """
        case .expandIdeas:
            return """
            현재 위키에 부족한 아이디어 페이지를 더 만들어줍니다.

            만들어지는 것:
            • wiki/ideas/<제목>.md 새 파일들
            • 각 아이디어마다 문제·해결·차별점·구현 방법 섹션

            언제 쓰나요? "아이디어가 더 필요해" 싶을 때. 부트스트랩 후 반복해서 돌릴수록 풀이 커집니다.
            """
        case .linkKeywords:
            return """
            ideas/ 페이지들을 훑고 핵심 키워드를 keywords/ 하위에 정리합니다.

            만들어지는 것:
            • wiki/keywords/<키워드>.md — 같은 키워드를 쓰는 아이디어 목록과 연결
            • 마인드맵의 키워드 노드와 연결되는 백링크

            언제 쓰나요? 아이디어가 어느 정도 쌓인 다음. 비슷한 아이디어 묶음을 보고 싶을 때.
            """
        case .mapCriteria:
            return """
            공고문의 심사 기준마다 페이지를 만들고, 그 기준에 잘 맞는 아이디어를 매핑합니다.

            만들어지는 것:
            • wiki/criteria/<기준>.md — 각 심사 항목별로 적합한 아이디어 후보
            • 점수 차이 / 보완 포인트 메모

            언제 쓰나요? 최종 제출 직전. "이 대회 기준에 우리 아이디어가 맞나?" 점검할 때.
            """
        case .compare:
            return """
            여러 아이디어를 한 표로 묶어 한눈에 비교합니다.

            만들어지는 것:
            • wiki/comparisons/<날짜>.md — 항목별(문제·해결·임팩트 등) 비교표

            언제 쓰나요? 두세 개 후보를 두고 고민할 때. 표로 보면 강약점이 선명해집니다.
            """
        case .strategy:
            return """
            지금까지 모인 위키를 종합해 제출 전략 초안을 만듭니다.

            만들어지는 것:
            • wiki/strategy/final.md — 어떤 아이디어를 어떤 각도로 밀지, 강조할 메시지·리스크·다음 액션

            언제 쓰나요? 거의 마지막. 최종 초안 탭에서 PT 형태로 다듬기 전에 큰 그림 잡을 때.
            """
        case .freeform:
            return """
            CLI에게 자유롭게 지시합니다. 위 6개 작업으로 안 맞는 특수 요청용.

            예시:
            • "ideas/payments-rebate.md 만 좀 더 한국 시장에 맞게 다시 써줘"
            • "criteria/ 폴더 전부 영어 버전을 영문 폴더에 복제해줘"

            언제 쓰나요? 위 정형 작업으로 안 되는 단발성 일.
            """
        }
    }
}

struct WikiTaskRequest: Hashable {
    var kind: WikiTaskKind
    var userInstruction: String = ""
    var tool: CLITool
    var role: Role?
}

struct WikiRun: Identifiable, Hashable {
    let id: UUID
    var projectID: UUID
    var kind: WikiTaskKind
    var cliName: String
    var status: RunStatus
    var changedFiles: [String]
    var stdoutText: String
    var stderrText: String
    var exitCode: Int32?
    var startedAt: Date?
    var finishedAt: Date?
    var durationSeconds: Double?
    var errorMessage: String?
}
