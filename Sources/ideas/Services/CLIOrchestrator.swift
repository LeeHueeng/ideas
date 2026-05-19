import Foundation
import SwiftUI

/// Orchestrates parallel CLI runs for a project and streams live stdout/stderr
/// chunks back into the @Published activeRuns array so the UI can render logs
/// as they arrive.
@MainActor
final class CLIOrchestrator: ObservableObject {
    @Published private(set) var activeRuns: [Run] = []
    @Published private(set) var isRunning: Bool = false
    @Published var ideaTimeout: TimeInterval = 180

    private var currentTask: Task<Void, Never>?

    /// Per-run chunk buffer shared with `readabilityHandler` closures running
    /// on background dispatch queues. A periodic main-actor `flushTask` drains
    /// this and applies the merged updates in one batch so a stream of small
    /// chunks (typical for `claude -p` or `codex exec --json`) doesn't fan
    /// out into hundreds of MainActor Tasks per second per CLI.
    private let chunkBuffer = ChunkBuffer()
    private var flushTask: Task<Void, Never>?

    /// Shared process registry — assigned by the dashboard so that one-shot
    /// CLI calls (combine, draft, wiki) and the parallel idea-generation runs
    /// land in the same table and can be stopped together.
    var processRegistry: ProcessRegistry?

    func runPlan(
        plan: [RunPlanItem],
        announcement: Announcement,
        projectID: UUID,
        projectKind: ProjectKind = .competition,
        techStack: TechStack = TechStack(),
        runNotes: String = "",
        workingDirectory: URL? = nil
    ) async -> (runs: [Run], ideas: [Idea]) {
        guard !plan.isEmpty else { return ([], []) }
        isRunning = true
        defer { isRunning = false }

        // Seed pending entries so the UI can render the row list immediately.
        var seeded: [Run] = []
        for item in plan where item.enabled {
            var run = Run.newPending(projectID: projectID, cliTool: item.cliTool, role: item.role)
            run.promptPreview = String(PromptBuilder.buildIdeaPrompt(announcement: announcement, role: item.role, kind: projectKind, techStack: techStack, runNotes: runNotes).prefix(280))
            run.status = .running
            run.startedAt = Date()
            seeded.append(run)
        }
        activeRuns = seeded

        startFlushLoopIfNeeded()

        let enabled = plan.filter { $0.enabled }
        let timeout = self.ideaTimeout

        let results = await withTaskGroup(of: (Run, Idea?).self, returning: [(Run, Idea?)].self) { group in
            for (index, item) in enabled.enumerated() {
                let runID = seeded[index].id
                let tool = item.cliTool
                let role = item.role
                let prompt = PromptBuilder.buildIdeaPrompt(announcement: announcement, role: role, kind: projectKind, techStack: techStack, runNotes: runNotes)

                // Capture the chunk buffer directly so the closures don't have
                // to hop to the main actor — they enqueue under a lock from
                // whatever background queue readabilityHandler runs on. The
                // flush loop will publish the merged result on the main actor.
                let buffer = self.chunkBuffer
                let onStdout: @Sendable (String) -> Void = { chunk in
                    buffer.enqueue(stdout: chunk, run: runID)
                }
                let onStderr: @Sendable (String) -> Void = { chunk in
                    buffer.enqueue(stderr: chunk, run: runID)
                }

                let registry = self.processRegistry
                group.addTask {
                    let request = CLIExecutionRequest(
                        tool: tool,
                        prompt: prompt,
                        timeout: timeout,
                        workingDirectory: workingDirectory
                    )
                    let adapter = CLIAdapterFactory.adapter(for: tool.kind)
                    let exec = await CLIExecutor.run(
                        request: request,
                        adapter: adapter,
                        onStdoutChunk: onStdout,
                        onStderrChunk: onStderr,
                        registry: registry,
                        registryKey: runID
                    )

                    let (finalRun, idea) = Self.finalize(
                        runID: runID,
                        projectID: projectID,
                        tool: tool,
                        role: role,
                        prompt: prompt,
                        exec: exec
                    )
                    return (finalRun, idea)
                }
            }
            var collected: [(Run, Idea?)] = []
            for await pair in group { collected.append(pair) }
            return collected
        }

        // Drain any final chunks before we reconcile so the last few bytes of
        // stdout aren't lost when finalize overwrites stdoutText with the
        // buffered total from CLIExecutor.
        flushChunks()

        // Reconcile final state.
        var finalRuns: [Run] = activeRuns
        var ideas: [Idea] = []
        for (run, idea) in results {
            if let idx = finalRuns.firstIndex(where: { $0.id == run.id }) {
                finalRuns[idx] = run
            } else {
                finalRuns.append(run)
            }
            if let idea { ideas.append(idea) }
        }
        activeRuns = finalRuns
        return (finalRuns, ideas)
    }

    func cancelAll() {
        currentTask?.cancel()
    }

    /// Stop one run (sends SIGTERM by default; `force` → SIGKILL).
    func cancelRun(_ runID: UUID, force: Bool) {
        processRegistry?.terminate(runID, force: force)
    }

    /// Stop every CLI run that this orchestrator launched. Combine/draft/wiki
    /// one-offs live on the dashboard's registry which is shared with us, so
    /// those die too.
    func cancelAllRuns(force: Bool) {
        processRegistry?.terminateAll(force: force)
    }

    // MARK: - Coalesced chunk flushing

    private func startFlushLoopIfNeeded() {
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard let self else { return }
                self.flushChunks()
                // Stop the loop once no run is still streaming. Saves wakeups
                // when the screen is idle but the orchestrator is alive.
                if !self.activeRuns.contains(where: { $0.status == .running }) {
                    self.flushTask = nil
                    return
                }
            }
        }
    }

    private func flushChunks() {
        let drained = chunkBuffer.drain()
        if drained.stdout.isEmpty && drained.stderr.isEmpty { return }
        // Mutate a local copy of the array, then publish once. Each
        // `activeRuns[idx].stdoutText.append(...)` triggers the @Published
        // setter, so doing 11 in a row used to fire 11 SwiftUI invalidations
        // per flush. With this batched assignment it's exactly 1.
        var local = activeRuns
        for (runID, chunk) in drained.stdout {
            guard let idx = local.firstIndex(where: { $0.id == runID }) else { continue }
            local[idx].stdoutText.append(chunk)
            if local[idx].stdoutText.utf8.count > 200_000 {
                local[idx].stdoutText = String(local[idx].stdoutText.suffix(120_000))
            }
        }
        for (runID, chunk) in drained.stderr {
            guard let idx = local.firstIndex(where: { $0.id == runID }) else { continue }
            local[idx].stderrText.append(chunk)
            if local[idx].stderrText.utf8.count > 100_000 {
                local[idx].stderrText = String(local[idx].stderrText.suffix(60_000))
            }
        }
        activeRuns = local
    }

    // MARK: - Result finalize

    nonisolated private static func finalize(
        runID: UUID,
        projectID: UUID,
        tool: CLITool,
        role: Role,
        prompt: String,
        exec: CLIExecutionResult
    ) -> (Run, Idea?) {
        var run = Run(
            id: runID,
            projectID: projectID,
            cliToolID: tool.id,
            cliName: tool.name,
            roleID: role.id,
            roleName: role.name,
            status: .running,
            promptPreview: String(prompt.prefix(280)),
            stdoutText: exec.stdout,
            stderrText: exec.stderr,
            exitCode: exec.exitCode,
            startedAt: nil,
            finishedAt: Date(),
            durationSeconds: exec.duration,
            errorMessage: nil,
            resultIdeaID: nil
        )

        if let launchError = exec.launchError {
            run.status = .failed
            run.errorMessage = launchError
            return (run, nil)
        }
        if exec.cancelled {
            run.status = .cancelled
            return (run, nil)
        }
        if exec.timedOut {
            run.status = .failed
            run.errorMessage = "timeout"
            return (run, nil)
        }
        if exec.exitCode != 0 && exec.stdout.isEmpty {
            run.status = .failed
            var msg = "exit \(exec.exitCode): \(String(exec.stderr.prefix(200)))"
            if exec.exitCode == 127 || exec.stderr.contains("No such file or directory") {
                msg += "\n\n힌트: PATH 문제일 수 있습니다. Codex/Claude CLI는 #!/usr/bin/env node 셔뱅으로 시작하는데, 앱이 node를 못 찾는 경우입니다. 터미널에서 `which node`로 경로 확인 후 그 디렉터리를 ~/.zprofile 의 PATH에 export 하거나, CLI 설정에서 '환경변수'에 PATH=... 를 추가하세요."
            }
            run.errorMessage = msg
            return (run, nil)
        }

        let idea = ResultParser.parse(
            rawOutput: exec.stdout,
            cliName: tool.name,
            roleName: role.name,
            runID: run.id
        )
        run.resultIdeaID = idea.id
        run.status = .completed
        return (run, idea)
    }
}

/// Lock-protected per-run chunk buffer. Writers are background dispatch queues
/// from `Pipe.readabilityHandler`; the single reader is `CLIOrchestrator`'s
/// main-actor flush loop.
final class ChunkBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutByRun: [UUID: String] = [:]
    private var stderrByRun: [UUID: String] = [:]

    func enqueue(stdout chunk: String, run: UUID) {
        lock.lock()
        stdoutByRun[run, default: ""].append(chunk)
        lock.unlock()
    }

    func enqueue(stderr chunk: String, run: UUID) {
        lock.lock()
        stderrByRun[run, default: ""].append(chunk)
        lock.unlock()
    }

    func drain() -> (stdout: [UUID: String], stderr: [UUID: String]) {
        lock.lock()
        let s = stdoutByRun
        let e = stderrByRun
        stdoutByRun.removeAll(keepingCapacity: true)
        stderrByRun.removeAll(keepingCapacity: true)
        lock.unlock()
        return (s, e)
    }
}
