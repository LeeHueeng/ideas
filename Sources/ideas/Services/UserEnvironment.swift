import Foundation

/// Resolves the user's interactive login-shell PATH and exposes it to CLI subprocesses.
///
/// macOS GUI apps launched via `open` inherit only launchd's bare PATH
/// (`/usr/bin:/bin:/usr/sbin:/sbin`). When we then exec a CLI like Codex whose
/// shebang is `#!/usr/bin/env node`, env can't find `node` (installed via
/// Homebrew, nvm, Volta, asdf, etc.) and the process exits 127 with
/// `env: node: No such file or directory`.
///
/// We work around this by spawning `zsh -lic 'echo $PATH'` once, capturing the
/// user's real PATH, and merging it into every subprocess environment.
enum UserEnvironment {
    private static let lock = NSLock()
    private static var cachedPath: String?
    private static var cachedHome: String?

    /// Synchronously resolved login-shell PATH. Safe to call from the main thread
    /// — uses NSLock around the underlying subprocess. Result is cached.
    /// Do NOT call this from a SwiftUI view body (it spawns a Process; same hazard
    /// as ShellLookup.which on the main thread).
    static func loginPath() -> String {
        lock.lock(); defer { lock.unlock() }
        if let cached = cachedPath { return cached }
        let resolved = readLoginShellPath() ?? defaultPath
        cachedPath = resolved
        return resolved
    }

    /// Async variant — preferred when called from views or anywhere on the main actor.
    static func loginPathAsync() async -> String {
        await Task.detached(priority: .utility) {
            loginPath()
        }.value
    }

    /// Warm the cache off the main thread. Called once at app launch.
    static func warmUp() {
        Task.detached(priority: .utility) {
            _ = loginPath()
        }
    }

    /// Merges the resolved PATH into a given environment dict. Use when spawning
    /// child processes.
    static func mergedEnvironment(extra: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let resolved = loginPath()
        let existing = env["PATH"] ?? ""
        env["PATH"] = combine(existing: existing, resolved: resolved)
        if env["HOME"] == nil, let home = ProcessInfo.processInfo.environment["HOME"] {
            env["HOME"] = home
        }
        for (k, v) in extra { env[k] = v }
        return env
    }

    private static let defaultPath = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    private static func combine(existing: String, resolved: String) -> String {
        // Preserve the order of `resolved` (user's preferred order) and append
        // anything from `existing` that wasn't already in `resolved`.
        let resolvedParts = resolved.split(separator: ":").map(String.init)
        var seen = Set(resolvedParts)
        var combined = resolvedParts
        for part in existing.split(separator: ":") {
            let s = String(part)
            if !seen.contains(s) {
                combined.append(s)
                seen.insert(s)
            }
        }
        // Make sure the homebrew & system paths are always present at the tail
        // as a safety net.
        for fallback in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] {
            if !seen.contains(fallback) {
                combined.append(fallback)
                seen.insert(fallback)
            }
        }
        return combined.joined(separator: ":")
    }

    private static func readLoginShellPath() -> String? {
        let candidates: [(URL, [String])] = [
            (URL(fileURLWithPath: "/bin/zsh"), ["-lic", "echo -n $PATH"]),
            (URL(fileURLWithPath: "/bin/zsh"), ["-lc", "echo -n $PATH"]),
            (URL(fileURLWithPath: "/bin/bash"), ["-lic", "echo -n $PATH"]),
            (URL(fileURLWithPath: "/bin/bash"), ["-lc", "echo -n $PATH"])
        ]
        for (shell, args) in candidates {
            if let result = runOnce(shell: shell, arguments: args), !result.isEmpty {
                return result
            }
        }
        return nil
    }

    private static func runOnce(shell: URL, arguments: [String]) -> String? {
        guard FileManager.default.fileExists(atPath: shell.path) else { return nil }
        let proc = Process()
        proc.executableURL = shell
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        // Keep the call short: 2-second hard cap.
        do { try proc.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(2.0)
        while proc.isRunning && Date() < deadline {
            usleep(20_000) // 20ms
        }
        if proc.isRunning {
            proc.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }
}
