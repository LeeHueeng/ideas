import Foundation

/// Low-level CLI executor. Spawns a Process with isolated pipes and enforces a timeout.
/// Used by CLIOrchestrator. Pure plumbing — no domain knowledge.
final class CLIExecutor {
    static func run(
        request: CLIExecutionRequest,
        adapter: CLIAdapter,
        onStdoutChunk: (@Sendable (String) -> Void)? = nil,
        onStderrChunk: (@Sendable (String) -> Void)? = nil,
        registry: ProcessRegistry? = nil,
        registryKey: UUID? = nil
    ) async -> CLIExecutionResult {
        let started = Date()
        let process = Process()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        let resolvedCommand: String
        if request.tool.command.hasPrefix("/") {
            resolvedCommand = request.tool.command
        } else if let p = ShellLookup.which(request.tool.command) {
            resolvedCommand = p
        } else {
            return CLIExecutionResult(
                stdout: "", stderr: "command not found: \(request.tool.command)",
                exitCode: -1, duration: 0, cancelled: false, timedOut: false,
                launchError: "command not found"
            )
        }

        // We previously wrapped commands in `/usr/bin/script -q /dev/null` to
        // get a PTY, hoping it would force line-buffered output. In practice
        // claude (`-p`) and codex (`exec --json`) already emit line-buffered
        // output through a regular pipe, and the PTY wrapper introduced more
        // problems than it solved — TUI escape sequences (mouse tracking,
        // cursor moves, OSC titles) plus the `^D` echo when our stdin EOFs.
        // Run the CLI directly. Strip remains as a safety net for any CLI
        // that still emits color codes via FORCE_COLOR etc.
        let finalArgs = adapter.arguments(for: request)
        let stdinAvailable = adapter.usesStdin(for: request)
        process.executableURL = URL(fileURLWithPath: resolvedCommand)
        process.arguments = finalArgs
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        if stdinAvailable {
            process.standardInput = Pipe()
        } else if let dn = try? FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/null")) {
            // Some CLIs probe stdin even when we hand the prompt via argv;
            // give them a quiet /dev/null instead of letting them inherit
            // whatever fd the parent had.
            process.standardInput = dn
        }

        if let wd = request.workingDirectory {
            process.currentDirectoryURL = wd
        }

        // Compose environment: user login-shell PATH (so node/python/etc resolve
        // even when the app was launched via `open` and inherits launchd's
        // limited PATH), then layer tool-specific overrides on top.
        var extraEnv = request.tool.environment
        // Disable ANSI color codes since the PTY wrapper makes the child
        // think it's attached to a terminal — most CLIs respect NO_COLOR.
        extraEnv["NO_COLOR"] = "1"
        extraEnv["FORCE_COLOR"] = "0"
        extraEnv["CLICOLOR"] = "0"
        // Hint to Python tools to disable stdout buffering specifically.
        extraEnv["PYTHONUNBUFFERED"] = "1"
        process.environment = UserEnvironment.mergedEnvironment(extra: extraEnv)

        // Thread-safe accumulators for the final result.
        let stdoutBuf = StreamBuffer()
        let stderrBuf = StreamBuffer()

        // readabilityHandler runs on a private dispatch queue. Capture only Sendable values.
        // PTY mode emits CRLF (`\r\n`) plus ANSI escape sequences (mouse
        // tracking like `\x1B[?1006h`, color, cursor moves, OSC titles) and
        // stray control bytes like `^D`. We buffer the *raw* output and strip
        // once at the end — chunk-level stripping breaks when an escape
        // sequence (e.g. `\x1B[<...m`) straddles two reads, leaving stray
        // fragments like `[<78` in the final text.
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            stdoutBuf.append(text)
            if let onStdoutChunk { onStdoutChunk(text) }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            stderrBuf.append(text)
            if let onStderrChunk { onStderrChunk(text) }
        }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            return CLIExecutionResult(
                stdout: "", stderr: error.localizedDescription, exitCode: -1,
                duration: Date().timeIntervalSince(started),
                cancelled: false, timedOut: false,
                launchError: error.localizedDescription
            )
        }

        // Register the live Process so UI cancel can find it. We register only
        // after `process.run()` succeeded so the registry never holds a
        // zombie reference.
        if let registry, let key = registryKey {
            registry.register(key, process)
        }
        defer {
            if let registry, let key = registryKey {
                registry.unregister(key)
            }
        }

        // Write stdin if we actually configured a stdin pipe (only when PTY is
        // off — in PTY mode the prompt is delivered via argv).
        if stdinAvailable, let stdinPipe = process.standardInput as? Pipe {
            if let data = request.prompt.data(using: .utf8) {
                do {
                    try stdinPipe.fileHandleForWriting.write(contentsOf: data)
                } catch {
                    // Best-effort; the process will see EOF or stderr will reflect.
                }
            }
            try? stdinPipe.fileHandleForWriting.close()
        }

        // Race process completion against timeout / cancellation.
        let timedOut = await withTaskCancellationHandler {
            await waitForExit(process: process, timeout: request.timeout)
        } onCancel: {
            if process.isRunning { process.terminate() }
        }

        // Drain any pending data and detach handlers.
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        let tail = stdoutPipe.fileHandleForReading.availableData
        if !tail.isEmpty, let s = String(data: tail, encoding: .utf8) {
            stdoutBuf.append(s)
            if let onStdoutChunk { onStdoutChunk(s) }
        }
        let etail = stderrPipe.fileHandleForReading.availableData
        if !etail.isEmpty, let s = String(data: etail, encoding: .utf8) {
            stderrBuf.append(s)
            if let onStderrChunk { onStderrChunk(s) }
        }

        let finalStdout = adapter.postProcess(stdout: stdoutBuf.snapshot(), stderr: stderrBuf.snapshot())
        let finalStderr = stderrBuf.snapshot()
        let cancelled = Task.isCancelled

        return CLIExecutionResult(
            stdout: finalStdout,
            stderr: finalStderr,
            exitCode: process.terminationStatus,
            duration: Date().timeIntervalSince(started),
            cancelled: cancelled,
            timedOut: timedOut,
            launchError: nil
        )
    }

    /// Returns true if timed out.
    private static func waitForExit(process: Process, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Task.isCancelled {
                process.terminate()
                return false
            }
            if Date() >= deadline {
                process.terminate()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                return true
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
}

/// Thread-safe string accumulator. Used to assemble final stdout/stderr while
/// readabilityHandler callbacks land on a background dispatch queue.
final class StreamBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: String = ""

    func append(_ chunk: String) {
        lock.lock(); defer { lock.unlock() }
        storage.append(chunk)
    }
    func snapshot() -> String {
        lock.lock(); defer { lock.unlock() }
        return storage
    }
}
