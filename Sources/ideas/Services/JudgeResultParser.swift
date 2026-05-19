import Foundation

/// Decodes `DraftEvaluation` from a judge CLI's stdout. Uses the same
/// tolerant 4-stage fallback as `ResultParser` so flaky models (fenced
/// JSON, envelope wrappers, extra prose) still produce a usable record.
enum JudgeResultParser {

    static func parse(
        rawOutput: String,
        draftID: UUID,
        judgeRoleName: String,
        cliName: String,
        expectedCriteria: [String]
    ) -> DraftEvaluation {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Try strict JSON
        if let result = tryDecode(trimmed, draftID: draftID, judgeRoleName: judgeRoleName, cliName: cliName, raw: rawOutput, expectedCriteria: expectedCriteria) {
            return result
        }
        // 2. Strip code fence
        if let fenced = stripFence(trimmed),
           let result = tryDecode(fenced, draftID: draftID, judgeRoleName: judgeRoleName, cliName: cliName, raw: rawOutput, expectedCriteria: expectedCriteria) {
            return result
        }
        // 3. First balanced {…}
        if let obj = firstJSONObject(in: trimmed),
           let result = tryDecode(obj, draftID: draftID, judgeRoleName: judgeRoleName, cliName: cliName, raw: rawOutput, expectedCriteria: expectedCriteria) {
            return result
        }
        // 4. Envelope unwrap (some CLIs wrap output in {"result": "..."})
        if let unwrapped = unwrapEnvelope(trimmed),
           let result = tryDecode(unwrapped, draftID: draftID, judgeRoleName: judgeRoleName, cliName: cliName, raw: rawOutput, expectedCriteria: expectedCriteria) {
            return result
        }

        // Fallback — preserve the raw text so the user can still read the
        // qualitative content even when our parser gave up.
        return DraftEvaluation(
            draftID: draftID,
            judgeRoleName: judgeRoleName,
            cliName: cliName,
            scores: expectedCriteria.map { DraftScore(criterion: $0, score: 0, reason: "(파싱 실패)") },
            commentary: "",
            rawOutput: rawOutput,
            parseFailed: true
        )
    }

    // MARK: - Stages

    private struct JudgeJSON: Decodable {
        struct ScoreJSON: Decodable {
            let criterion: String
            let score: Int
            let reason: String?
        }
        let scores: [ScoreJSON]?
        let commentary: String?
        let strengths: [String]?
        let weaknesses: [String]?
        let suggestions: [String]?
    }

    private static func tryDecode(
        _ candidate: String,
        draftID: UUID,
        judgeRoleName: String,
        cliName: String,
        raw: String,
        expectedCriteria: [String]
    ) -> DraftEvaluation? {
        guard let data = candidate.data(using: .utf8) else { return nil }
        guard let json = try? JSONDecoder().decode(JudgeJSON.self, from: data) else { return nil }
        let parsedScores = (json.scores ?? []).map {
            DraftScore(criterion: $0.criterion, score: clamp($0.score), reason: $0.reason ?? "")
        }
        // Backfill any expected criterion the model omitted so the table
        // renders uniformly.
        var scores = parsedScores
        for c in expectedCriteria where !scores.contains(where: { $0.criterion == c }) {
            scores.append(DraftScore(criterion: c, score: 0, reason: "(응답 누락)"))
        }
        return DraftEvaluation(
            draftID: draftID,
            judgeRoleName: judgeRoleName,
            cliName: cliName,
            scores: scores,
            commentary: json.commentary ?? "",
            strengths: json.strengths ?? [],
            weaknesses: json.weaknesses ?? [],
            suggestions: json.suggestions ?? [],
            rawOutput: raw,
            parseFailed: false
        )
    }

    private static func clamp(_ s: Int) -> Int { max(0, min(5, s)) }

    private static func stripFence(_ text: String) -> String? {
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

    private static func firstJSONObject(in text: String) -> String? {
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

    private static func unwrapEnvelope(_ text: String) -> String? {
        // Look for {"result": "..."} or {"response": "..."} or {"content": "..."}.
        struct Envelope: Decodable {
            let result: String?
            let response: String?
            let content: String?
            let output: String?
        }
        guard let data = text.data(using: .utf8),
              let env = try? JSONDecoder().decode(Envelope.self, from: data) else {
            return nil
        }
        return env.result ?? env.response ?? env.content ?? env.output
    }
}
