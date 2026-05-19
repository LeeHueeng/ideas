import Foundation

/// Plain-form constraints the user wants every AI run to respect.
/// Empty fields mean "no preference / decide for me", and the prompt
/// builder skips them. Fields are free text so the user can write any
/// tech they want — we don't enforce a closed list.
struct TechStack: Codable, Hashable {
    var formFactor: FormFactor = .unspecified
    var frontend: String = ""
    var backend: String = ""
    var database: String = ""
    var ai: String = ""
    var infra: String = ""
    var other: String = ""

    /// Whether the user filled out anything at all. Used to skip the prompt
    /// section entirely when blank — keeps the LLM from hallucinating a
    /// stack we never asked for.
    var hasAnything: Bool {
        formFactor != .unspecified ||
            !frontend.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !backend.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !database.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !ai.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !infra.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !other.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    enum FormFactor: String, Codable, Hashable, CaseIterable, Identifiable {
        case unspecified
        case web
        case mobileApp
        case desktop
        case embedded
        case cli
        case service       // 백엔드/서버만, 사용자 UI는 외부
        case mixed

        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .unspecified: return "정해지지 않음"
            case .web:         return "웹"
            case .mobileApp:   return "모바일 앱"
            case .desktop:     return "데스크톱"
            case .embedded:    return "임베디드 / IoT"
            case .cli:         return "CLI / 스크립트"
            case .service:     return "백엔드 서비스"
            case .mixed:       return "복합 (앱+웹 등)"
            }
        }

        var iconName: String {
            switch self {
            case .unspecified: return "questionmark.circle"
            case .web:         return "globe"
            case .mobileApp:   return "iphone"
            case .desktop:     return "desktopcomputer"
            case .embedded:    return "cpu"
            case .cli:         return "terminal"
            case .service:     return "server.rack"
            case .mixed:       return "rectangle.3.group"
            }
        }
    }

    /// Multi-line prompt block to embed in idea/draft prompts. Returns an
    /// empty string when nothing is set so the prompt stays clean.
    func promptBlock() -> String {
        guard hasAnything else { return "" }
        var lines: [String] = ["[사용자의 기술 선호 — 이 제약을 우선 고려해서 답하라]"]
        if formFactor != .unspecified {
            lines.append("- 형태: \(formFactor.displayName)")
        }
        let pairs: [(String, String)] = [
            ("프런트엔드", frontend),
            ("백엔드", backend),
            ("DB", database),
            ("AI / 모델", ai),
            ("인프라 / 배포", infra),
            ("기타", other)
        ]
        for (label, value) in pairs {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lines.append("- \(label): \(trimmed)")
            }
        }
        lines.append("- 사용자가 비워둔 영역은 너의 추천을 적되, 추천 항목은 '추천:' 접두어를 붙여서 사용자가 골라 쓴 것과 구분되게 표시하라.")
        return lines.joined(separator: "\n")
    }
}
