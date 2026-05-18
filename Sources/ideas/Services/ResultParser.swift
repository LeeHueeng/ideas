import Foundation

struct ParsedIdeaJSON: Decodable {
    var idea_title: String?
    var one_liner: String?
    var problem: String?
    var target_user: String?
    var solution: String?
    var differentiation: String?
    var implementation: String?
    var required_tech: [String]?
    var keywords: [String]?
    var score: ScoreJSON?
    var risks: [String]?
    var next_steps: [String]?

    struct ScoreJSON: Decodable {
        var creativity: Int?
        var feasibility: Int?
        var impact: Int?
        var fit_to_criteria: Int?
    }
}

struct ResultParser {
    /// Parse arbitrary CLI output into an Idea, with multiple fallback layers.
    static func parse(rawOutput: String, cliName: String, roleName: String, runID: UUID) -> Idea {
        var idea = Idea.placeholder(cli: cliName, role: roleName)
        idea.runID = runID
        idea.rawText = rawOutput

        if let parsed = tryStrictJSON(rawOutput), hasIdeaContent(parsed) {
            applyParsed(parsed, into: &idea)
            return idea
        }
        // Strip code fences and retry
        if let stripped = stripCodeFence(rawOutput),
           let parsed = tryStrictJSON(stripped),
           hasIdeaContent(parsed) {
            applyParsed(parsed, into: &idea)
            return idea
        }
        // Walk every balanced {…} in the text and use the FIRST one whose
        // shape looks like our idea schema (has title/one_liner/solution).
        // Without this check Codex's `{"type":"thread.started",…}` gets
        // accepted prematurely (all fields are optional, so it parses fine
        // but yields an empty idea).
        for candidate in findAllJSONObjects(in: rawOutput) {
            if let parsed = tryStrictJSON(candidate), hasIdeaContent(parsed) {
                applyParsed(parsed, into: &idea)
                return idea
            }
        }
        // Envelope unwrap: claude `--output-format json` puts the response in
        // `result`; codex JSONL puts it in `item.text`. Collect all such
        // string-valued fields, then re-run the parser on the longest one.
        if let envelope = tryEnvelopeText(rawOutput) {
            for candidate in findAllJSONObjects(in: envelope) {
                if let parsed = tryStrictJSON(candidate), hasIdeaContent(parsed) {
                    applyParsed(parsed, into: &idea)
                    return idea
                }
            }
            applyTextFallback(envelope, into: &idea)
            return idea
        }
        // Last-resort: heuristic text extraction
        applyTextFallback(rawOutput, into: &idea)
        return idea
    }

    /// A parsed JSON is considered a real idea only if it carries at least one
    /// signature field. Prevents accepting CLI envelope/JSONL headers as ideas.
    private static func hasIdeaContent(_ p: ParsedIdeaJSON) -> Bool {
        let signals: [String?] = [p.idea_title, p.one_liner, p.problem, p.solution, p.differentiation]
        for s in signals {
            if let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        if let kw = p.keywords, !kw.isEmpty { return true }
        return false
    }

    // MARK: - Helpers

    private static func applyParsed(_ p: ParsedIdeaJSON, into idea: inout Idea) {
        idea.title = nonEmpty(p.idea_title) ?? idea.title
        idea.oneLiner = p.one_liner ?? ""
        idea.problem = p.problem ?? ""
        idea.targetUser = p.target_user ?? ""
        idea.solution = p.solution ?? ""
        idea.differentiation = p.differentiation ?? ""
        idea.implementation = p.implementation ?? ""
        idea.requiredTech = p.required_tech ?? []
        idea.keywords = p.keywords ?? []
        idea.risks = p.risks ?? []
        idea.nextSteps = p.next_steps ?? []
        idea.score = IdeaScore(
            creativity: p.score?.creativity ?? 0,
            feasibility: p.score?.feasibility ?? 0,
            impact: p.score?.impact ?? 0,
            fitToCriteria: p.score?.fit_to_criteria ?? 0
        )
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }

    private static func tryStrictJSON(_ text: String) -> ParsedIdeaJSON? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ParsedIdeaJSON.self, from: data)
    }

    private static func stripCodeFence(_ text: String) -> String? {
        // Look for ```json ... ``` or ``` ... ```
        let pattern = "```(?:json)?\\s*([\\s\\S]*?)```"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        if let match = regex.firstMatch(in: text, options: [], range: range),
           match.numberOfRanges >= 2,
           let inner = Range(match.range(at: 1), in: text) {
            return String(text[inner])
        }
        return nil
    }

    /// Returns every top-level balanced `{…}` object found in `text`, in
    /// document order. Used when output is JSONL or has multiple JSON blobs.
    private static func findAllJSONObjects(in text: String) -> [String] {
        var results: [String] = []
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "{" {
                if let end = balancedEndIndex(in: text, from: idx) {
                    results.append(String(text[idx...end]))
                    idx = text.index(after: end)
                    continue
                }
            }
            idx = text.index(after: idx)
        }
        return results
    }

    /// Given a `{` at `start`, walk forward respecting string literals and
    /// escapes to find the matching `}`. Returns nil if unbalanced.
    private static func balancedEndIndex(in text: String, from start: String.Index) -> String.Index? {
        var depth = 0
        var inString = false
        var escape = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if escape {
                escape = false
            } else if inString {
                if ch == "\\" { escape = true }
                else if ch == "\"" { inString.toggle() }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 { return idx }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func findFirstJSONObject(in text: String) -> String? {
        // Find the first balanced { ... } in the text.
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escape = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if escape { escape = false } else if ch == "\\" && inString {
                escape = true
            } else if ch == "\"" {
                inString.toggle()
            } else if !inString {
                if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func tryEnvelopeText(_ text: String) -> String? {
        // Claude `-p --output-format json` returns an envelope like:
        // { "type": "result", "subtype": "success", "result": "<assistant text>", ... }
        // Codex `exec --json` streams JSONL events.
        // Heuristic: scan for the largest string field named "result", "text", or "content".
        guard let data = text.data(using: .utf8) else { return nil }
        var best: String?
        if let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            collectStrings(from: obj, keys: ["result", "text", "content"], into: &best)
            if let best, !best.isEmpty { return best }
        }
        // JSONL: try each line
        let lines = text.split(separator: "\n")
        for raw in lines {
            if let data = String(raw).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                collectStrings(from: obj, keys: ["result", "text", "content", "message"], into: &best)
            }
        }
        return best
    }

    private static func collectStrings(from obj: Any, keys: Set<String>, into best: inout String?) {
        if let dict = obj as? [String: Any] {
            for (k, v) in dict {
                if keys.contains(k.lowercased()), let s = v as? String, !s.isEmpty {
                    if best == nil || s.count > (best?.count ?? 0) {
                        best = s
                    }
                }
                collectStrings(from: v, keys: keys, into: &best)
            }
        } else if let arr = obj as? [Any] {
            for v in arr { collectStrings(from: v, keys: keys, into: &best) }
        }
    }

    private static func applyTextFallback(_ text: String, into idea: inout Idea) {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var titleSet = false
        for line in lines where !line.isEmpty {
            if !titleSet && line.count <= 60 {
                idea.title = line.trimmingCharacters(in: CharacterSet(charactersIn: "#-* ."))
                titleSet = true
            } else if idea.oneLiner.isEmpty && line.count > 10 && line.count <= 160 {
                idea.oneLiner = line
            } else if idea.problem.isEmpty && line.localizedCaseInsensitiveContains("문제") {
                idea.problem = line
            } else if idea.solution.isEmpty && (line.localizedCaseInsensitiveContains("해결") || line.localizedCaseInsensitiveContains("solution")) {
                idea.solution = line
            }
        }
        if !titleSet { idea.title = "파싱 실패 — 원문 확인" }
        idea.keywords = SimpleKeywordExtractor.topKeywords(in: text, limit: 8)
    }
}
