import Foundation
import SwiftUI

/// Runs wiki-update tasks via CLI agents that operate on the project directory directly.
@MainActor
final class WikiOrchestrator: ObservableObject {
    @Published private(set) var wikiRuns: [WikiRun] = []
    @Published private(set) var isRunning: Bool = false
    @Published var wikiTimeout: TimeInterval = 600 // 10 minutes — wiki tasks may write many files

    let wikiManager: WikiManager
    var processRegistry: ProcessRegistry?

    init(wikiManager: WikiManager) {
        self.wikiManager = wikiManager
    }

    func run(request: WikiTaskRequest, project: Project, registryKey: UUID? = nil) async -> WikiRun {
        isRunning = true
        defer { isRunning = false }

        wikiManager.ensureLayout(for: project)
        let projectDir = wikiManager.projectRoot(for: project)
        let snapshot = wikiManager.snapshot(for: project)
        let rawIndex = enumerateRawSources(for: project)

        let prompt = WikiPromptBuilder.build(
            request: request,
            announcement: project.announcement,
            existingSnapshot: snapshot,
            rawIndex: rawIndex
        )

        var wikiRun = WikiRun(
            id: UUID(),
            projectID: project.id,
            kind: request.kind,
            cliName: request.tool.name,
            status: .running,
            changedFiles: [],
            stdoutText: "",
            stderrText: "",
            exitCode: nil,
            startedAt: Date(),
            finishedAt: nil,
            durationSeconds: nil,
            errorMessage: nil
        )
        wikiRuns.insert(wikiRun, at: 0)

        let started = Date()
        let execRequest = CLIExecutionRequest(
            tool: request.tool,
            prompt: prompt,
            timeout: wikiTimeout,
            workingDirectory: projectDir
        )
        let adapter = CLIAdapterFactory.adapter(for: request.tool.kind)
        let exec = await CLIExecutor.run(
            request: execRequest,
            adapter: adapter,
            registry: processRegistry,
            registryKey: registryKey
        )

        wikiRun.stdoutText = exec.stdout
        wikiRun.stderrText = exec.stderr
        wikiRun.exitCode = exec.exitCode
        wikiRun.durationSeconds = exec.duration
        wikiRun.finishedAt = Date()

        if let launchError = exec.launchError {
            wikiRun.status = .failed
            wikiRun.errorMessage = launchError
        } else if exec.cancelled {
            wikiRun.status = .cancelled
        } else if exec.timedOut {
            wikiRun.status = .failed
            wikiRun.errorMessage = "timeout"
        } else if exec.exitCode != 0 && exec.stdout.isEmpty {
            wikiRun.status = .failed
            wikiRun.errorMessage = "exit \(exec.exitCode): \(String(exec.stderr.prefix(200)))"
        } else {
            wikiRun.status = .completed
        }

        // Even on failure, surface any files that were created/modified during the attempt.
        let parsedChanged = parseChangedFiles(from: exec.stdout)
        let onDiskChanged = wikiManager.filesChangedSince(started, for: project)
        let merged = Array(Set(parsedChanged + onDiskChanged)).sorted()
        wikiRun.changedFiles = merged

        if let idx = wikiRuns.firstIndex(where: { $0.id == wikiRun.id }) {
            wikiRuns[idx] = wikiRun
        }
        return wikiRun
    }

    private func enumerateRawSources(for project: Project) -> [String] {
        let fm = FileManager.default
        let raw = wikiManager.rawDirectory(for: project)
        guard let enumerator = fm.enumerator(at: raw, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        var paths: [String] = []
        let root = wikiManager.projectRoot(for: project).path + "/"
        for case let url as URL in enumerator {
            if !url.hasDirectoryPath {
                paths.append(url.path.replacingOccurrences(of: root, with: ""))
            }
        }
        return paths.sorted()
    }

    private func parseChangedFiles(from stdout: String) -> [String] {
        guard let range = stdout.range(of: "CHANGED_FILES:") else { return [] }
        let tail = stdout[range.upperBound...]
        var result: [String] = []
        for raw in tail.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- ") {
                result.append(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
            } else if line.isEmpty && !result.isEmpty {
                break
            }
        }
        return result
    }
}
