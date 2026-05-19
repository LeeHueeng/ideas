import Foundation

/// Shared attribution string + helpers for assembling the multi-draft export
/// payload. Lives outside `ExportService` so both Markdown and PDF paths can
/// reuse the same trailer + draft-combining logic.
enum ExportFooter {
    static let appAttribution = "hueeng ideas"
    static let appURL = "https://github.com/LeeHueeng/ideas"

    /// Appended at the end of every Markdown export and rendered into the PDF
    /// page body so the attribution survives even when readers strip metadata.
    static let markdownTrailer = """


    ---

    *[\(appAttribution)](\(appURL)) 앱에서 제작되었습니다.*
    """

    /// Compose a single Markdown document from one or more FinalDrafts.
    /// Headers are repeated only when there is more than one draft so a single
    /// export reads cleanly without an outer wrapper.
    static func combinedMarkdown(_ drafts: [FinalDraft], projectName: String) -> String {
        guard !drafts.isEmpty else { return "" }
        if drafts.count == 1 {
            return drafts[0].content
        }
        var sections: [String] = []
        sections.append("# \(projectName) — 기획서 모음")
        sections.append("")
        sections.append("총 \(drafts.count)개의 기획서가 포함되어 있습니다.")
        sections.append("")
        for (i, draft) in drafts.enumerated() {
            sections.append("---")
            sections.append("")
            sections.append("## \(i + 1). \(draft.ideaTitle)")
            sections.append("")
            sections.append("_출처 CLI: \(draft.cliName)" +
                            (draft.roleName.map { " · \($0)" } ?? "") +
                            "_")
            sections.append("")
            sections.append(draft.content)
            sections.append("")
        }
        return sections.joined(separator: "\n")
    }
}
