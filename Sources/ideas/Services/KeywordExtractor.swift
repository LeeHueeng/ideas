import Foundation
import NaturalLanguage

enum SimpleKeywordExtractor {
    /// Lightweight extraction using NaturalLanguage tokenizer + tag filtering.
    static func topKeywords(in text: String, limit: Int = 12) -> [String] {
        guard !text.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text

        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text

        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range])
            guard token.count >= 2 else { return true }
            if isStopword(token) { return true }
            let lower = token.lowercased()
            // Skip pure numbers
            if Int(lower) != nil { return true }
            // Skip if any non-letter
            let normalized = lower.trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if normalized.isEmpty { return true }
            // Keep nouns, proper nouns, mixed CJK/Latin if NaturalLanguage can't tag
            let (tag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass)
            if let tag {
                switch tag {
                case .noun, .otherWord:
                    counts[normalized, default: 0] += 1
                default:
                    break
                }
            } else {
                counts[normalized, default: 0] += 1
            }
            return true
        }
        let sorted = counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }
        return Array(sorted.prefix(limit).map { $0.key })
    }

    static func aggregateKeywords(from ideas: [Idea], limit: Int = 20) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for idea in ideas {
            for raw in idea.keywords {
                let k = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.isEmpty else { continue }
                counts[k, default: 0] += 1
            }
        }
        return counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(limit)
            .map { ($0.key, $0.value) }
    }

    private static let stopwords: Set<String> = [
        "the", "and", "a", "an", "of", "to", "in", "for", "with", "is", "are", "this", "that",
        "그리고", "또는", "하지만", "그러나", "있다", "있는", "있습니다", "한다", "하는", "통해", "위해",
        "을", "를", "이", "가", "은", "는", "에", "와", "과", "의", "도", "만", "들", "각", "수", "것", "등",
        "있을", "수도", "있어", "되는", "되어", "있고", "처럼", "같은", "같이", "그", "이러한", "그런",
        "or", "if", "not", "by", "on", "as", "at", "from", "be", "it", "its", "your", "you", "we", "our"
    ]

    private static func isStopword(_ token: String) -> Bool {
        stopwords.contains(token.lowercased())
    }
}
