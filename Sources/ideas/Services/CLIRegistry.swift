import Foundation

final class CLIRegistry {
    let store: ProjectStore

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private let decoder = JSONDecoder()

    init(store: ProjectStore) {
        self.store = store
    }

    private var toolsURL: URL {
        store.rootURL.appendingPathComponent("cli_tools.json")
    }

    func loadTools() -> [CLITool] {
        guard let data = try? Data(contentsOf: toolsURL),
              let list = try? decoder.decode([CLITool].self, from: data) else {
            return []
        }
        return migrateLegacy(list)
    }

    /// Upgrade tool configs from earlier versions of the app:
    /// - Strip Claude's `--output-format json` (buffers + breaks streaming).
    /// - Strip `--skip-git-repo-check` (doesn't exist in Claude Code ≥ 2.x).
    /// - Add `--dangerously-skip-permissions` so Claude can run inside the
    ///   non-git project workspace without the trust-dialog refusal.
    private func migrateLegacy(_ tools: [CLITool]) -> [CLITool] {
        var migrated = tools
        var changed = false
        for i in migrated.indices {
            if migrated[i].kind == .claude {
                var args = migrated[i].arguments

                // Drop legacy `--output-format json` pair.
                if let idx = args.firstIndex(of: "--output-format"),
                   idx + 1 < args.count,
                   args[idx + 1] == "json" {
                    args.remove(at: idx + 1)
                    args.remove(at: idx)
                    changed = true
                }
                // Drop legacy `--skip-git-repo-check` (no longer a real flag).
                if let idx = args.firstIndex(of: "--skip-git-repo-check") {
                    args.remove(at: idx)
                    changed = true
                }
                // Ensure `-p` is present.
                if !args.contains("-p") && !args.contains("--print") {
                    args.insert("-p", at: 0)
                    changed = true
                }
                // Ensure `--dangerously-skip-permissions` is present.
                if !args.contains("--dangerously-skip-permissions") {
                    args.append("--dangerously-skip-permissions")
                    changed = true
                }
                migrated[i].arguments = args
            }
            if migrated[i].kind == .codex {
                var args = migrated[i].arguments
                // Ensure `--skip-git-repo-check` is present somewhere after `exec`.
                if !args.contains("--skip-git-repo-check") {
                    if let execIdx = args.firstIndex(of: "exec") {
                        args.insert("--skip-git-repo-check", at: execIdx + 1)
                    } else {
                        args.insert("--skip-git-repo-check", at: 0)
                    }
                    migrated[i].arguments = args
                    changed = true
                }
                // Clear stale model selections from previous app versions.
                // The real model names changed (gpt-5-codex → gpt-5.3-codex,
                // gpt-5 → gpt-5.5, etc). Anything that doesn't match the
                // current preset gets reset to nil so Codex picks its default.
                let validCodexModels: Set<String> = [
                    "gpt-5.5", "gpt-5.4", "gpt-5.4-mini",
                    "gpt-5.3-codex", "gpt-5.3-codex-spark", "gpt-5.2"
                ]
                if let m = migrated[i].model?.trimmingCharacters(in: .whitespaces),
                   !m.isEmpty,
                   !validCodexModels.contains(m) {
                    migrated[i].model = nil
                    changed = true
                }
            }
        }
        if changed {
            saveTools(migrated)
        }
        return migrated
    }

    func saveTools(_ tools: [CLITool]) {
        guard let data = try? encoder.encode(tools) else { return }
        try? data.write(to: toolsURL, options: .atomic)
    }

    func detectInstalledTools() -> [CLITool] {
        var tools: [CLITool] = []
        let candidates: [(CLIKind, String, () -> CLITool)] = [
            (.claude, "claude", { CLITool.claudeDefault() }),
            (.codex, "codex", { CLITool.codexDefault() }),
            (.gemini, "gemini", { CLITool.geminiDefault() })
        ]
        for (_, binary, makeDefault) in candidates {
            var tool = makeDefault()
            if let resolved = ShellLookup.which(binary) {
                tool.command = resolved
                tool.detected = true
                tool.isEnabled = true
            } else {
                tool.isEnabled = false
                tool.detected = false
            }
            tools.append(tool)
        }
        return tools
    }

    /// Synchronous variant — DO NOT call from SwiftUI view body.
    func diagnose(_ tool: CLITool) -> CLIDiagnostic {
        let fm = FileManager.default
        if tool.command.isEmpty {
            return CLIDiagnostic(installed: false, executable: false, note: "명령어가 비어있습니다.")
        }
        let path = (tool.command.hasPrefix("/") ? tool.command : (ShellLookup.which(tool.command) ?? ""))
        if path.isEmpty {
            return CLIDiagnostic(installed: false, executable: false, note: "PATH에서 찾을 수 없습니다.")
        }
        let isExec = fm.isExecutableFile(atPath: path)
        return CLIDiagnostic(installed: true, executable: isExec, note: isExec ? "사용 가능" : "실행 권한이 없습니다.")
    }

    /// Async variant — safe to await from views.
    func diagnoseAsync(_ tool: CLITool) async -> CLIDiagnostic {
        if tool.command.isEmpty {
            return CLIDiagnostic(installed: false, executable: false, note: "명령어가 비어있습니다.")
        }
        let path: String
        if tool.command.hasPrefix("/") {
            path = tool.command
        } else {
            path = (await ShellLookup.whichAsync(tool.command)) ?? ""
        }
        if path.isEmpty {
            return CLIDiagnostic(installed: false, executable: false, note: "PATH에서 찾을 수 없습니다.")
        }
        let isExec = FileManager.default.isExecutableFile(atPath: path)
        return CLIDiagnostic(installed: true, executable: isExec, note: isExec ? "사용 가능" : "실행 권한이 없습니다.")
    }

    static func detectInstalledToolsAsync() async -> [CLITool] {
        await Task.detached(priority: .utility) {
            var tools: [CLITool] = []
            let candidates: [(String, () -> CLITool)] = [
                ("claude", { CLITool.claudeDefault() }),
                ("codex", { CLITool.codexDefault() }),
                ("gemini", { CLITool.geminiDefault() })
            ]
            for (binary, makeDefault) in candidates {
                var tool = makeDefault()
                if let resolved = ShellLookup.which(binary) {
                    tool.command = resolved
                    tool.detected = true
                    tool.isEnabled = true
                } else {
                    tool.isEnabled = false
                    tool.detected = false
                }
                tools.append(tool)
            }
            return tools
        }.value
    }
}

struct CLIDiagnostic {
    var installed: Bool
    var executable: Bool
    var note: String
}

enum ShellLookup {
    /// Synchronous lookup. MUST NOT be called from the SwiftUI main-thread view body —
    /// it spawns a Process and waits for it, which re-enters the run loop and trips
    /// AttributeGraph preconditions. Use `whichAsync(_:)` from views.
    static func which(_ binary: String) -> String? {
        // 1) Fast path: scan the resolved user PATH directly without spawning a shell.
        let path = UserEnvironment.loginPath()
        for dir in path.split(separator: ":") {
            let candidate = String(dir) + "/" + binary
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        // 2) Fallback: ask the login shell directly (handles aliases / functions
        //    that put binaries in unusual locations).
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v \(binary)"]
        process.environment = UserEnvironment.mergedEnvironment()
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// Async lookup. Runs on a detached background task; safe to await from the main actor.
    static func whichAsync(_ binary: String) async -> String? {
        await Task.detached(priority: .utility) {
            which(binary)
        }.value
    }
}
