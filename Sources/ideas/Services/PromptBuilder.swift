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

    /// Renders the optional "방향성·참고사항" block. Empty string when the
    /// user hasn't typed anything so the prompt stays clean.
    private static func directionBlock(_ notes: String) -> String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return """

        [방향성·참고사항 — 이 제약/지향을 모든 제안에 우선 반영하라]
        \(clipText(trimmed, maxChars: 2000))
        """
    }

    static func buildIdeaPrompt(announcement: Announcement, role: Role, kind: ProjectKind = .competition, techStack: TechStack = TechStack(), runNotes: String = "") -> String {
        let trimmedRaw = clipText(announcement.rawText, maxChars: 6000)
        let stackBlock = techStack.promptBlock()
        let stackSection = stackBlock.isEmpty ? "" : "\n\n\(stackBlock)\n\n결과 JSON의 `required_tech` 배열은 위 선호와 일치하도록 채워라. 사용자가 비워둔 영역만 너의 추천을 더해라."
        let directionSection = directionBlock(runNotes)
        switch kind {
        case .competition:
            return """
            너는 공모전 아이디어 기획 전문가다.

            아래 공고문을 분석하고, 이 대회에 제출할 수 있는 아이디어 1개를 제안하라.

            이번 실행에서 너의 역할은 "\(role.name)"이다.
            \(role.instruction)

            반드시 아래 JSON 형식으로만 답하라. 코드블록이나 설명 문장은 포함하지 마라.

            \(outputSchema)

            score 값은 1~5의 정수다. 1=낮음, 5=매우 높음.\(stackSection)\(directionSection)

            [공고문 요약]
            \(announcement.summaryBlock)

            [공고문 원문]
            \(trimmedRaw)
            """
        case .ideaHelper:
            return """
            너는 1인 창업/사이드 프로젝트 기획 코치다.

            사용자가 거칠게 적은 아이디어 메모를 분석하고, 발전시킬 만한 구체적인 아이디어 1개를 제안하라.
            여러 번 호출되므로 매번 같은 메모에서 다른 각도/시도를 뽑아내라.

            이번 실행에서 너의 역할은 "\(role.name)"이다.
            \(role.instruction)

            반드시 아래 JSON 형식으로만 답하라. 코드블록이나 설명 문장은 포함하지 마라.

            \(outputSchema)

            score 값은 1~5의 정수다. 1=낮음, 5=매우 높음.
            대회가 아니므로 "심사 기준 적합도"(fit_to_criteria)는 "사용자의 메모와의 정합성"으로 해석해서 매겨라.\(stackSection)\(directionSection)

            [사용자 메모]
            \(trimmedRaw)
            """
        case .validation:
            return """
            너는 기획서 검증 전문가다.

            사용자가 이미 작성한 아래 기획서를 읽고, 이 기획서에 **추가하거나 보완할** 아이디어 1개를 제안하라.
            새 프로젝트를 처음부터 설계하는 게 아니다. 기존 기획서의 방향과 핵심은 유지하면서 빠진 관점·약점·확장 기회를 짚어내라.

            이번 실행에서 너의 역할은 "\(role.name)"이다.
            \(role.instruction)

            제안할 수 있는 카테고리 (어디에 해당하는지 idea_title 앞에 [카테고리] 접두어로 표시):
            - [보완] 약점·구멍을 메우는 아이디어
            - [확장] 적용 범위·기능을 넓히는 아이디어
            - [검증] 핵심 가정을 빠르게 테스트할 실험·지표
            - [차별화] 경쟁/대안 대비 강점을 만들 요소
            - [리스크] 미리 피해야 할 함정·반대 시나리오
            여러 번 호출되므로 매번 다른 카테고리/각도를 뽑아내라.

            반드시 아래 JSON 형식으로만 답하라. 코드블록이나 설명 문장은 포함하지 마라.

            \(outputSchema)

            score 값은 1~5의 정수다. 1=낮음, 5=매우 높음.
            "심사 기준 적합도"(fit_to_criteria)는 "원본 기획서와의 정합성·기여도"로 해석해서 매겨라.\(stackSection)\(directionSection)

            [원본 기획서]
            \(trimmedRaw)
            """
        }
    }

    static func buildCombinePrompt(announcement: Announcement, ideas: [Idea], role: Role? = nil, runNotes: String = "") -> String {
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

        \(outputSchema)\(directionBlock(runNotes))

        [공고문 요약]
        \(announcement.summaryBlock)

        [선택된 아이디어]
        \(blocks)
        """
    }

    static func buildFinalDraftPrompt(announcement: Announcement, idea: Idea, kind: ProjectKind = .competition, techStack: TechStack = TechStack(), runNotes: String = "") -> String {
        let intro: String
        let sections: String
        let contextBlockLabel: String
        let contextBlockBody: String
        switch kind {
        case .competition:
            intro = "너는 공모전 기획서 작성 전문가다.\n\n아래 공고문과 아이디어를 기반으로 제출용 기획서 초안을 작성하라."
            sections = """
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
            """
            contextBlockLabel = "[공고문 요약]"
            contextBlockBody = announcement.summaryBlock
        case .ideaHelper:
            intro = "너는 1인 창업/사이드 프로젝트 기획 코치다.\n\n사용자의 거친 메모와 그 위에서 발전시킨 아이디어를 기반으로 발표·공유에 쓸 수 있는 기획서 초안을 작성하라."
            sections = """
            1. 한 줄 요약
            2. 풀려는 문제
            3. 대상 사용자
            4. 해결 방식 (사용 흐름)
            5. 핵심 기능 (3-5개)
            6. 차별성 (경쟁/대안 대비)
            7. 구현 계획 (기술 스택 + MVP 범위)
            8. 리스크와 검증 가설
            9. 다음 액션 (이번 주 / 이번 달)
            10. 한 줄 카피
            """
            contextBlockLabel = "[사용자 메모]"
            contextBlockBody = announcement.rawText
        case .validation:
            intro = """
            너는 기획서 검증 전문가다.

            아래의 [원본 기획서]와 거기에 추가된 [선택된 아이디어]를 결합해 더 완성도 높은 새 버전의 기획서를 작성하라.
            원본의 핵심 방향과 톤을 유지하되, 추가 아이디어가 자연스럽게 녹아 들어가게 통합하라. 단순 부록처럼 붙이지 마라.
            """
            sections = """
            1. 한 줄 요약
            2. 풀려는 문제 (원본 + 보강)
            3. 대상 사용자
            4. 해결 방식 (사용 흐름)
            5. 핵심 기능 (변경/추가 표시)
            6. 차별성 (경쟁/대안 대비, 강화된 부분 명시)
            7. 구현 계획
            8. 리스크와 검증 가설 (이번에 추가/수정된 항목 강조)
            9. 다음 액션
            10. 한 줄 카피
            """
            contextBlockLabel = "[원본 기획서]"
            contextBlockBody = announcement.rawText
        }
        let stackBlock = techStack.promptBlock()
        let stackSection = stackBlock.isEmpty ? "" : "\n\n\(stackBlock)\n\n구현 계획 섹션은 위 선호를 그대로 반영해서 작성하라."
        return """
        \(intro)

        반드시 다음 마크다운 섹션을 모두 포함하라:
        \(sections)\(stackSection)\(directionBlock(runNotes))

        \(contextBlockLabel)
        \(contextBlockBody)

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

    /// "아이디어 도우미" 모드: 사용자가 거칠게 적은 메모 한 덩이를 받아
    /// 발표용 기획서 초안 마크다운으로 다듬게 한다. 기존 `buildFinalDraftPrompt`
    /// 는 공모전 컨텍스트(공고문 + 점수 매겨진 아이디어 카드)에 묶여 있어서
    /// 자유 메모용으로는 분리한다.
    static func buildHelperDraftPrompt(memo: String, previousDraft: String?, runNotes: String = "") -> String {
        let trimmedMemo = clipText(memo, maxChars: 8000)
        let previousBlock: String
        if let prev = previousDraft, !prev.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            previousBlock = """

            [이전 초안 — 이번엔 이걸 참고하되 메모의 새 내용·바뀐 방향을 우선하라]
            \(clipText(prev, maxChars: 6000))
            """
        } else {
            previousBlock = ""
        }

        return """
        너는 1인 창업/사이드 프로젝트 기획 코치다.
        사용자가 거칠게 적은 아이디어 메모를 읽고, 발표·제출에 쓸 수 있는 기획서 초안으로 다듬는다.

        반드시 마크다운으로만 답하라. 코드블록이나 메타 설명은 넣지 마라.

        다음 섹션을 이 순서로 모두 채워라. 메모에 정보가 부족하면 가장 그럴듯한 추정을 적되, 추정한 부분은 끝에 _(추정)_ 이라고 표시하라.

        # {간결한 프로젝트 제목 — 메모를 한 줄로 요약하는 카피}

        ## 한 줄 요약
        한 문장으로 무엇을 하는 서비스/제품인지 적는다.

        ## 풀려는 문제
        - 누구의 어떤 불편/욕구를 해결하는가
        - 왜 지금 이 문제를 다루는가

        ## 대상 사용자
        - 핵심 사용자 페르소나 (한두 명)
        - 진입 채널 (어디서 만나는지)

        ## 해결 방식
        사용자 입장에서 어떻게 동작하는지, 흐름이나 시나리오로 설명.

        ## 핵심 기능 (3-5개)
        - 기능 이름 — 한 줄 설명

        ## 차별성
        기존 대안 대비 무엇이 다른가. 비교할 만한 경쟁 제품/방식도 명시.

        ## 구현 계획
        - 사용할 기술 스택 (가능하면 구체적으로)
        - 최소 기능 제품(MVP)으로 우선 만들 것
        - 이후 단계로 확장할 것

        ## 리스크와 가설
        - 가장 큰 가정 (틀리면 전제가 무너지는 것)
        - 빠르게 검증할 방법

        ## 다음 액션 (이번 주 / 다음 한 달)
        구체적인 to-do 리스트.

        규칙:
        - 메모가 짧으면 짧은 대로, 너무 길어진 헛소리로 채우지 마라.
        - 시간/숫자는 메모에 명시된 것만. 임의로 "월 사용자 10만 명" 같은 가짜 KPI를 만들지 마라.
        - 어조는 담백하게. 마케팅 미사여구는 줄이고, 사실 + 판단 위주.
        \(directionBlock(runNotes))
        \(previousBlock)

        [사용자 메모]
        \(trimmedMemo)
        """
    }

    /// 최종 초안 1건을 1명의 심사위원이 평가하게 만드는 프롬프트.
    /// 응답은 strict JSON (코드펜스 없이) — 우리는 그것을 파싱해서
    /// `DraftEvaluation`을 만든다.
    static func buildJudgePrompt(
        draft: FinalDraft,
        role: Role,
        criteria: [String],
        kind: ProjectKind,
        announcementContext: String
    ) -> String {
        let criteriaItems = criteria.map { "        {\"criterion\": \"\($0)\", \"score\": 0, \"reason\": \"...\"}" }
            .joined(separator: ",\n")
        let schema = """
        {
          "scores": [
        \(criteriaItems)
          ],
          "commentary": "한 문단으로 총평",
          "strengths": ["..."],
          "weaknesses": ["..."],
          "suggestions": ["..."]
        }
        """

        let context: String
        switch kind {
        case .competition:
            context = """
            [공고문 컨텍스트]
            \(announcementContext)
            """
        case .ideaHelper:
            context = """
            [원본 메모]
            \(announcementContext)
            """
        case .validation:
            context = """
            [원본 기획서 — 이 문서가 채점 대상]
            \(announcementContext)
            """
        }

        return """
        너는 \(role.name) 역할의 심사위원이다. 사용자의 기획서 초안에 점수를 매기고 코멘트를 남겨라.

        \(role.instruction)

        반드시 아래 JSON 형식으로만 답하라. 코드블록(```), 메타 설명, 어떤 추가 텍스트도 절대 출력하지 마라.

        \(schema)

        규칙:
        - score는 1~5 정수다. 1=매우 낮음, 3=평범, 5=매우 우수.
        - reason은 짧고 구체적으로. "좋다/나쁘다"만으로 끝내지 마라.
        - scores 배열의 criterion 값과 개수는 위 스키마와 정확히 같아야 한다. 새 항목을 추가하거나 빼지 마라.
        - commentary는 2~4문장. 첫 문장에 핵심 판단을 담아라.
        - strengths, weaknesses, suggestions는 각각 2-4개의 짧은 문장 또는 어구.

        \(context)

        [평가할 기획서 — 출처 아이디어: \(draft.ideaTitle)]
        \(clipText(draft.content, maxChars: 9000))
        """
    }

    private static func clipText(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        let idx = text.index(text.startIndex, offsetBy: maxChars)
        return String(text[..<idx]) + "\n\n[...truncated...]"
    }
}
