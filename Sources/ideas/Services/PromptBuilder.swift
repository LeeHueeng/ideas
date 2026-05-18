import Foundation

struct PromptBuilder {
    static let outputSchema: String = """
    {
      "idea_title": "string",
      "one_liner": "string",
      "problem": "string",
      "target_user": "string",
      "solution": "string",
      "differentiation": "string",
      "implementation": "string",
      "required_tech": ["string"],
      "keywords": ["string"],
      "score": {
        "creativity": 0,
        "feasibility": 0,
        "impact": 0,
        "fit_to_criteria": 0
      },
      "risks": ["string"],
      "next_steps": ["string"]
    }
    """

    static func buildIdeaPrompt(announcement: Announcement, role: Role) -> String {
        let trimmedRaw = clipText(announcement.rawText, maxChars: 6000)
        return """
        너는 공모전 아이디어 기획 전문가다.

        아래 공고문을 분석하고, 이 대회에 제출할 수 있는 아이디어 1개를 제안하라.

        이번 실행에서 너의 역할은 "\(role.name)"이다.
        \(role.instruction)

        반드시 아래 JSON 형식으로만 답하라. 코드블록이나 설명 문장은 포함하지 마라.

        \(outputSchema)

        score 값은 1~5의 정수다. 1=낮음, 5=매우 높음.

        [공고문 요약]
        \(announcement.summaryBlock)

        [공고문 원문]
        \(trimmedRaw)
        """
    }

    static func buildCombinePrompt(announcement: Announcement, ideas: [Idea], role: Role? = nil) -> String {
        let blocks = ideas.enumerated().map { (i, idea) in
            """
            ### 아이디어 \(i + 1): \(idea.title)
            한 줄: \(idea.oneLiner)
            문제: \(idea.problem)
            해결: \(idea.solution)
            차별점: \(idea.differentiation)
            키워드: \(idea.keywords.joined(separator: ", "))
            """
        }.joined(separator: "\n\n")

        let roleBlock: String
        if let role {
            roleBlock = """

            [너의 관점]
            이번 합성에서 너는 "\(role.name)" 관점을 강조한다.
            \(role.instruction)
            """
        } else {
            roleBlock = ""
        }

        return """
        너는 공모전 아이디어 합성 전문가다.
        \(roleBlock)
        아래에 사용자가 선택한 \(ideas.count)개의 아이디어가 있다.
        이들의 강점과 키워드를 조합해 하나의 새로운 콘셉트로 정리하라.
        서로 충돌하는 부분은 가장 강력한 방향으로 통합하고, 단순 합집합이 아닌 시너지가 나는 콘셉트를 만들어라.

        반드시 아래 JSON 형식으로만 답하라. 코드블록이나 설명 문장은 포함하지 마라.

        \(outputSchema)

        [공고문 요약]
        \(announcement.summaryBlock)

        [선택된 아이디어]
        \(blocks)
        """
    }

    static func buildFinalDraftPrompt(announcement: Announcement, idea: Idea) -> String {
        """
        너는 공모전 기획서 작성 전문가다.

        아래 공고문과 아이디어를 기반으로 제출용 기획서 초안을 작성하라.

        반드시 다음 마크다운 섹션을 모두 포함하라:
        1. 문제 배경
        2. 아이디어 개요
        3. 대상 사용자
        4. 서비스 흐름
        5. 핵심 기능
        6. 차별성
        7. 구현 계획
        8. 기대 효과
        9. 심사 기준 대응표 (공고 심사 기준을 항목별로 표 형식으로)
        10. 발표용 한 줄 카피

        [공고문 요약]
        \(announcement.summaryBlock)

        [선택된 아이디어]
        제목: \(idea.title)
        한 줄: \(idea.oneLiner)
        문제: \(idea.problem)
        해결: \(idea.solution)
        차별점: \(idea.differentiation)
        구현: \(idea.implementation)
        키워드: \(idea.keywords.joined(separator: ", "))
        리스크: \(idea.risks.joined(separator: " / "))
        다음 단계: \(idea.nextSteps.joined(separator: " / "))
        """
    }

    /// Asks the LLM to extract structured fields from a messy raw announcement.
    /// Useful when the heuristic AnnouncementExtractor fails on broken PDF
    /// linebreaks, OCR junk, or tables flattened to whitespace.
    static func buildAnnouncementExtractPrompt(rawText: String) -> String {
        let clipped = clipText(rawText, maxChars: 12000)
        return """
        너는 공모전 공고문 정보 추출 전문가다.

        아래는 PDF에서 추출된 거친 원문이라 줄바꿈, 띄어쓰기, 표 정렬이 깨져 있을 수 있다.
        의미를 이해해서 다음 JSON 형식으로만 답하라. 코드블록이나 설명 문장은 포함하지 마라.

        {
          "title": "",
          "host": "",
          "topic": "",
          "participant_target": "",
          "deliverables": "",
          "criteria": "",
          "schedule": "",
          "restrictions": ""
        }

        규칙:
        - title: 대회명/공모전명. 부제가 있으면 같이 적어라.
        - host: 주최/주관 기관 (콤마로 구분).
        - topic: 공모 주제와 범위. 핵심 키워드 포함.
        - participant_target: 참가 자격, 팀 구성 제한.
        - deliverables: 제출해야 할 자료 종류 (기획서/영상/PPT 등).
        - criteria: 심사 기준 항목들 (있는 그대로 나열).
        - schedule: 접수 시작·마감, 예선·본선·시상식 일정.
        - restrictions: 표절 금지, 결격 사유, 분량 제한 같은 규칙.
        - 정보가 없으면 빈 문자열을 둬라. 절대 임의로 만들지 마라.

        [공고문 원문]
        \(clipped)
        """
    }

    private static func clipText(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        let idx = text.index(text.startIndex, offsetBy: maxChars)
        return String(text[..<idx]) + "\n\n[...truncated...]"
    }
}
