import Foundation

/// Builds prompts that ask a CLI agent (Claude Code / Codex / etc.) to *write files* into
/// the project wiki. Inspired by Karpathy's LLM Wiki pattern: the model is responsible for
/// keeping a long-lived Markdown knowledge base in sync with raw sources.
struct WikiPromptBuilder {
    static func build(request: WikiTaskRequest,
                      announcement: Announcement,
                      existingSnapshot: WikiSnapshot,
                      rawIndex: [String]) -> String {
        let rawList = rawIndex.isEmpty ? "(없음)" : rawIndex.map { "- \($0)" }.joined(separator: "\n")
        let wikiList = wikiListing(existingSnapshot)
        let roleBlock = request.role.map {
            "\n[너의 관점]\n이번 작업에서 너는 \"\($0.name)\" 관점으로 작성한다.\n\($0.instruction)\n"
        } ?? ""

        return """
        너는 공모전 아이디어 위키를 관리하는 작가다.
        프로젝트 폴더는 이미 현재 작업 디렉터리로 설정되어 있다.

        # 폴더 규칙
        - `raw/` : 공고문/참고자료/사용자 메모. 읽기만 한다.
        - `wiki/` : 너가 작성하고 갱신하는 Markdown 위키.
            - `wiki/index.md` : 위키의 진입점
            - `wiki/ideas/` : 아이디어 페이지 (한 파일에 한 아이디어, 파일명 `NNN-slug.md`)
            - `wiki/keywords/` : 키워드 페이지
            - `wiki/criteria/` : 심사 기준 페이지
            - `wiki/comparisons/` : 비교표
            - `wiki/strategy/` : 최종 제출 전략 문서
            - `wiki/notes/` : 보조 메모

        # 이번 작업
        \(request.kind.displayName) — \(request.kind.defaultBriefing)
        \(roleBlock)
        \(extraInstruction(request))

        # 파일 작업 규칙
        1. 새 파일을 만들 때 파일명은 `NNN-slug.md` (예: `001-ai-recycle-coach.md`) 형식이다.
        2. 기존 파일이 있으면 통째로 덮어쓰지 말고 의미 있는 항목만 추가하거나 수정한다.
        3. 모든 페이지의 첫 줄은 `# 제목` 형식의 H1 한 줄로 시작한다.
        4. 페이지 끝에는 `## 관련 문서` 섹션을 두고 다른 위키 페이지를 `[[wiki/ideas/001-foo.md]]` 형태로 연결한다.
        5. 표가 필요하면 GitHub 스타일 Markdown 표를 쓴다.
        6. `wiki/index.md` 는 항상 마지막에 갱신해 새로 추가된 페이지로 가는 링크를 정리한다.

        # 공고문 요약
        \(announcement.summaryBlock)

        # 현재 raw 자료 목록
        \(rawList)

        # 현재 위키 페이지 목록
        \(wikiList)

        이 작업이 끝나면 변경/생성한 파일 경로 목록을 마지막에 다음과 같이 출력하라.
        ```
        CHANGED_FILES:
        - wiki/ideas/001-foo.md
        - wiki/index.md
        ```
        """
    }

    private static func extraInstruction(_ request: WikiTaskRequest) -> String {
        if !request.userInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\n# 추가 지시\n\(request.userInstruction)\n"
        }
        return ""
    }

    private static func wikiListing(_ snapshot: WikiSnapshot) -> String {
        guard !snapshot.pages.isEmpty else { return "(없음)" }
        var lines: [String] = []
        for section in WikiSection.allCases {
            let pages = snapshot.pages(in: section)
            guard !pages.isEmpty else { continue }
            lines.append("\n## \(section.displayName)")
            for page in pages {
                lines.append("- \(page.relativePath) — \(page.title)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
