import Foundation

struct Role: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var purpose: String
    var instruction: String
    var isBuiltIn: Bool

    static let defaults: [Role] = [
        Role(id: UUID(), name: "심사위원 관점", purpose: "평가 기준에 잘 맞는 아이디어",
             instruction: "공고문의 평가 기준에 정확히 부합하면서도 창의적인 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "기술 창업가 관점", purpose: "기술성과 사업성 강화",
             instruction: "기술 기반 스타트업이 실제 빌드해 사업화할 수 있는 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "대학생 실행 관점", purpose: "실제 구현 가능한 아이디어",
             instruction: "한두 명의 대학생 팀이 한 학기 안에 만들 수 있는 현실적인 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "사회문제 해결 관점", purpose: "공익성·파급력 강화",
             instruction: "사회·환경 문제를 구체적으로 해결하는 공익 가치 중심의 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "디자인씽킹 관점", purpose: "사용자 문제 중심",
             instruction: "특정 사용자의 페인 포인트를 깊이 파고들어 행동 변화를 만드는 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "데이터/AI 관점", purpose: "데이터 활용 강화",
             instruction: "데이터와 AI를 핵심 엔진으로 사용하는 새로운 서비스 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "저비용 MVP 관점", purpose: "빠르게 만들 수 있는 아이디어",
             instruction: "1~2주 안에 MVP를 만들 수 있는 단순하고 실행 가능한 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "파격적 관점", purpose: "독창성 강화",
             instruction: "관습을 깨고 심사위원이 한 번도 본 적 없는 파격적인 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "운영자 관점", purpose: "운영성 검토",
             instruction: "운영 비용, 유지보수, 사용자 지원 측면에서 지속 가능한 아이디어를 제안하라.",
             isBuiltIn: true),
        Role(id: UUID(), name: "반대자 관점", purpose: "리스크·약점 분석",
             instruction: "이 공모 주제에서 잘 안 되는 방향이 무엇인지 짚고, 그것을 피한 안전한 아이디어를 제안하라.",
             isBuiltIn: true)
    ]
}
