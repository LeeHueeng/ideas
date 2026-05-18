import Foundation

struct AnnouncementExtractor {
    static func extract(from rawText: String, filename: String? = nil) -> Announcement {
        let cleaned = normalize(rawText)
        var a = Announcement.empty()
        a.rawText = rawText
        a.sourceFilename = filename
        a.title = guessTitle(rawText: rawText, cleaned: cleaned, filename: filename)
        a.host = matchValue(in: cleaned, keys: ["주최", "주관", "Host", "Organized by", "주최/주관"]) ?? ""
        a.topic = matchValue(in: cleaned, keys: ["주제", "Theme", "Topic", "분야"]) ?? ""
        a.participantTarget = matchValue(in: cleaned, keys: ["참가 대상", "참가대상", "지원 대상", "지원자격", "Eligibility", "대상"]) ?? ""
        a.deliverables = matchValue(in: cleaned, keys: ["제출물", "제출 자료", "제출서류", "Deliverables", "출품물"]) ?? ""
        a.criteria = matchValue(in: cleaned, keys: ["심사 기준", "심사기준", "평가 기준", "평가기준", "Judging", "Criteria"]) ?? ""
        a.schedule = matchValue(in: cleaned, keys: ["일정", "접수 기간", "접수기간", "마감", "Schedule", "Deadline", "기간"]) ?? ""
        a.restrictions = matchValue(in: cleaned, keys: ["제한", "유의 사항", "유의사항", "금지", "Restrictions", "조건"]) ?? ""
        return a
    }

    private static func normalize(_ text: String) -> String {
        var t = text
        t = t.replacingOccurrences(of: "\r", with: "\n")
        // Collapse 3+ blank lines
        while t.contains("\n\n\n") {
            t = t.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return t
    }

    private static func guessTitle(rawText: String, cleaned: String, filename: String?) -> String {
        let lines = cleaned.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        for line in lines {
            if line.count >= 6, line.count <= 80,
               !line.hasPrefix("-"),
               !line.hasPrefix("•") {
                return String(line)
            }
        }
        if let filename {
            return (filename as NSString).deletingPathExtension
        }
        return "(제목 미상)"
    }

    private static func matchValue(in text: String, keys: [String]) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var result: [String] = []
        var captureRemaining = 0

        for raw in lines {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if captureRemaining > 0 && !startsWithKnownKey(line) {
                result.append(line)
                captureRemaining -= 1
                continue
            }
            captureRemaining = 0

            for key in keys {
                let candidates = ["\(key):", "\(key) :", "\(key)：", "\(key) -", "[\(key)]", "■ \(key)", "▶ \(key)", "● \(key)", "▷ \(key)", "◾ \(key)"]
                for cand in candidates {
                    if line.localizedCaseInsensitiveContains(cand) {
                        if let range = line.range(of: cand, options: .caseInsensitive) {
                            let value = String(line[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " :：-•|"))
                            if !value.isEmpty {
                                result.append(value)
                            }
                            captureRemaining = 2 // capture up to next 2 continuation lines
                            break
                        }
                    }
                }
                if captureRemaining > 0 { break }
            }
        }
        let joined = result.joined(separator: " / ")
        return joined.isEmpty ? nil : joined
    }

    private static func startsWithKnownKey(_ line: String) -> Bool {
        let allKeys = ["주최", "주관", "주제", "참가 대상", "참가대상", "지원 대상", "지원자격", "대상", "제출물", "제출 자료", "제출서류", "심사 기준", "심사기준", "평가 기준", "평가기준", "일정", "접수 기간", "접수기간", "마감", "제한", "유의 사항", "유의사항", "금지", "조건"]
        for k in allKeys {
            if line.hasPrefix("\(k):") || line.hasPrefix("\(k) :") || line.hasPrefix("\(k)：") || line.hasPrefix("[\(k)]") {
                return true
            }
        }
        return false
    }
}
