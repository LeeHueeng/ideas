import Foundation

struct ExportService {
    static func projectMarkdown(_ project: Project) -> String {
        var lines: [String] = []
        lines.reserveCapacity(8 + project.ideas.count * 14)

        lines.append("# \(project.name)")
        lines.append("")
        lines.append("_\(formattedDate(project.updatedAt)) 기준_")
        lines.append("")
        lines.append("## 공고문 요약")
        lines.append("")
        lines.append(project.announcement.summaryBlock)
        lines.append("")

        if !project.ideas.isEmpty {
            lines.append("## 아이디어")
            lines.append("")
            for (i, idea) in project.ideas.enumerated() {
                lines.append("### \(i + 1). \(idea.title)")
                if !idea.oneLiner.isEmpty { lines.append("- 한 줄: \(idea.oneLiner)") }
                lines.append("- 출처: \(idea.sourceCLI) / \(idea.sourceRole)")
                if !idea.problem.isEmpty { lines.append("- 문제: \(idea.problem)") }
                if !idea.targetUser.isEmpty { lines.append("- 대상: \(idea.targetUser)") }
                if !idea.solution.isEmpty { lines.append("- 해결: \(idea.solution)") }
                if !idea.differentiation.isEmpty { lines.append("- 차별성: \(idea.differentiation)") }
                if !idea.implementation.isEmpty { lines.append("- 구현: \(idea.implementation)") }
                if !idea.requiredTech.isEmpty { lines.append("- 기술: \(idea.requiredTech.joined(separator: ", "))") }
                if !idea.keywords.isEmpty { lines.append("- 키워드: \(idea.keywords.joined(separator: ", "))") }
                if !idea.risks.isEmpty { lines.append("- 리스크: \(idea.risks.joined(separator: " / "))") }
                if !idea.nextSteps.isEmpty { lines.append("- 다음 단계: \(idea.nextSteps.joined(separator: " / "))") }
                lines.append("- 점수: 창의 \(idea.score.creativity) · 실현 \(idea.score.feasibility) · 임팩트 \(idea.score.impact) · 기준 적합 \(idea.score.fitToCriteria)")
                lines.append("")
            }
        }

        if !project.finalDrafts.isEmpty {
            lines.append("## 최종 기획 초안")
            lines.append("")
            // Most recent first to match the in-app list ordering.
            let sorted = project.finalDrafts.sorted { $0.updatedAt > $1.updatedAt }
            for (i, draft) in sorted.enumerated() {
                if sorted.count > 1 {
                    lines.append("### \(i + 1). \(draft.ideaTitle) — \(draft.cliName)")
                    lines.append("")
                }
                lines.append(draft.content)
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func ideasCSV(_ project: Project) -> String {
        var rows: [String] = []
        rows.reserveCapacity(project.ideas.count + 1)
        rows.append("title,source_cli,role,one_liner,creativity,feasibility,impact,fit,keywords")
        for idea in project.ideas {
            let row = [
                csvEscape(idea.title),
                csvEscape(idea.sourceCLI),
                csvEscape(idea.sourceRole),
                csvEscape(idea.oneLiner),
                String(idea.score.creativity),
                String(idea.score.feasibility),
                String(idea.score.impact),
                String(idea.score.fitToCriteria),
                csvEscape(idea.keywords.joined(separator: "|"))
            ].joined(separator: ",")
            rows.append(row)
        }
        return rows.joined(separator: "\n")
    }

    private static func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    private static func formattedDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }
}
