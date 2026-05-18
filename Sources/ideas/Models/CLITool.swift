import Foundation

enum CLIInputMode: String, Codable, CaseIterable, Identifiable {
    case stdin
    case argument
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .stdin: return "표준입력으로 전달 (stdin)"
        case .argument: return "명령줄 인자로 전달"
        }
    }

    var shortName: String {
        switch self {
        case .stdin: return "표준입력"
        case .argument: return "명령줄 인자"
        }
    }
}

enum CLIKind: String, Codable, CaseIterable, Identifiable {
    case claude
    case codex
    case gemini
    case custom
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        case .custom: return "커스텀 CLI"
        }
    }

    /// Suggested model presets per CLI. Users can also type a custom value.
    var modelPresets: [String] {
        switch self {
        case .claude:
            return [
                "claude-opus-4-7",
                "claude-sonnet-4-6",
                "claude-haiku-4-5",
                "opus",
                "sonnet",
                "haiku"
            ]
        case .codex:
            // Verified against `codex` interactive model picker.
            return [
                "gpt-5.5",
                "gpt-5.4",
                "gpt-5.4-mini",
                "gpt-5.3-codex",
                "gpt-5.3-codex-spark",
                "gpt-5.2"
            ]
        case .gemini:
            return [
                "gemini-2.5-pro",
                "gemini-2.5-flash",
                "gemini-2.0-pro"
            ]
        case .custom:
            return []
        }
    }
}

struct CLITool: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var kind: CLIKind
    var command: String
    var arguments: [String]
    var inputMode: CLIInputMode
    var workingDirectory: String?
    var environment: [String: String]
    var isEnabled: Bool
    var detected: Bool
    var notes: String
    var model: String?

    static func claudeDefault(command: String = "claude") -> CLITool {
        // - `-p` print/streaming mode (no REPL, tokens flow live to stdout).
        // - `--dangerously-skip-permissions` bypasses Claude's trusted-directory
        //   check + tool permission prompts so it can run inside the app's
        //   project workspace under ~/Library/Application Support/ideas (which
        //   isn't a git repo). The app owns this workspace and the user opted
        //   in by installing Claude Code + using this app, so the trust bypass
        //   is appropriate here. Without it Claude exits with
        //   "Not inside a trusted directory".
        // - We deliberately omit `--output-format json` because that buffers
        //   the full response and breaks live log streaming.
        CLITool(
            id: UUID(),
            name: "Claude Code",
            kind: .claude,
            command: command,
            arguments: ["-p", "--dangerously-skip-permissions"],
            inputMode: .stdin,
            workingDirectory: nil,
            environment: [:],
            isEnabled: true,
            detected: false,
            notes: "Anthropic Claude Code CLI in print mode (streaming text).",
            model: nil
        )
    }

    static func codexDefault(command: String = "codex") -> CLITool {
        // - `exec` non-interactive subcommand
        // - `--json` emits JSONL events (streaming-friendly for live logs)
        // - `--sandbox read-only` restricts file writes (we don't need writes
        //   for idea generation; wiki orchestrator overrides this).
        // - `--skip-git-repo-check` lets Codex run inside the app's project
        //   workspace under ~/Library/Application Support/ideas, which isn't
        //   a git repo. Without it Codex exits with "Not inside a trusted
        //   directory".
        // - Trailing `-` reads the prompt from stdin.
        CLITool(
            id: UUID(),
            name: "Codex",
            kind: .codex,
            command: command,
            arguments: ["exec", "--skip-git-repo-check", "--json", "--sandbox", "read-only", "-"],
            inputMode: .stdin,
            workingDirectory: nil,
            environment: [:],
            isEnabled: true,
            detected: false,
            notes: "OpenAI Codex CLI in exec mode.",
            model: nil
        )
    }

    static func geminiDefault(command: String = "gemini") -> CLITool {
        CLITool(
            id: UUID(),
            name: "Gemini",
            kind: .gemini,
            command: command,
            arguments: ["-p"],
            inputMode: .stdin,
            workingDirectory: nil,
            environment: [:],
            isEnabled: false,
            detected: false,
            notes: "Google Gemini CLI.",
            model: nil
        )
    }

    static func customTemplate() -> CLITool {
        CLITool(
            id: UUID(),
            name: "커스텀 CLI",
            kind: .custom,
            command: "",
            arguments: [],
            inputMode: .stdin,
            workingDirectory: nil,
            environment: [:],
            isEnabled: false,
            detected: false,
            notes: "",
            model: nil
        )
    }
}
