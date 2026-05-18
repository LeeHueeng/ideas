import Foundation

/// Strips terminal control noise that leaks through when a CLI is wrapped in a
/// PTY (via `/usr/bin/script`):
/// - CRLF → LF
/// - CSI escape sequences: `\x1B[…<final>` (colors, cursor moves, mouse
///   tracking like `\x1B[?1006h` / `\x1B[?1003h`)
/// - OSC escape sequences: `\x1B]…BEL` (window title, hyperlinks)
/// - Bare `\x1B` and other C0/C1 control bytes (^D, ^M, etc), keeping
///   newlines and tabs which carry real content.
enum TTYNoise {
    static func strip(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "\n")
        s = applyRegex(s, pattern: csiPattern)
        s = applyRegex(s, pattern: oscPattern)
        s = applyRegex(s, pattern: bareEscPattern)
        // Drop remaining control characters except \n and \t. Keeps multibyte
        // UTF-8 sequences intact since we filter by Unicode scalar values.
        var out = String.UnicodeScalarView()
        out.reserveCapacity(s.unicodeScalars.count)
        for sc in s.unicodeScalars {
            let v = sc.value
            if v == 0x09 || v == 0x0A {
                out.append(sc)
            } else if v < 0x20 || v == 0x7F {
                continue
            } else {
                out.append(sc)
            }
        }
        return String(out)
    }

    // ECMA-48 CSI: ESC '[' P...P I...I F
    //   P = parameter byte  0x30–0x3F  (digits, ':', ';', '<', '=', '>', '?')
    //   I = intermediate    0x20–0x2F  (space, '!'..'/')
    //   F = final byte      0x40–0x7E  ('@'..'~')
    // The old pattern only allowed `?`, `>`, `!` as the parameter prefix, which
    // missed mouse-mode reports like `\x1B[<78;42;15M` — those leaked through
    // and the trailing ESC strip left visible `[<78;42;15M` fragments.
    private static let csiPattern = "\\x1B\\[[\\x30-\\x3F]*[\\x20-\\x2F]*[\\x40-\\x7E]"
    private static let oscPattern = "\\x1B\\][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\)"
    private static let bareEscPattern = "\\x1B[@-Z\\\\-_]"

    private static func applyRegex(_ s: String, pattern: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return s }
        let range = NSRange(s.startIndex..., in: s)
        return regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
    }
}
