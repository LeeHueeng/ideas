import Foundation

/// Thread-safe map of "logical job key → spawned `Process`". Every CLI
/// invocation (orchestrator parallel runs, combine, final draft, announcement
/// interpret, wiki tasks) registers its `Process` here so the UI can stop one
/// or all of them on demand.
///
/// `terminate(_:force:)` sends SIGTERM by default; `force: true` sends SIGKILL.
/// The cooperative `CLIExecutor.waitForExit` is already polling
/// `process.isRunning`, so once we terminate the child it observes the exit
/// and returns naturally.
final class ProcessRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var processes: [UUID: Process] = [:]

    func register(_ key: UUID, _ proc: Process) {
        lock.lock()
        processes[key] = proc
        lock.unlock()
    }

    func unregister(_ key: UUID) {
        lock.lock()
        processes.removeValue(forKey: key)
        lock.unlock()
    }

    func terminate(_ key: UUID, force: Bool) {
        lock.lock()
        let proc = processes[key]
        lock.unlock()
        guard let proc, proc.isRunning else { return }
        signal(proc, force: force)
    }

    func terminateAll(force: Bool) {
        lock.lock()
        let snapshot = Array(processes.values)
        lock.unlock()
        for proc in snapshot where proc.isRunning {
            signal(proc, force: force)
        }
    }

    var isEmpty: Bool {
        lock.lock(); defer { lock.unlock() }
        return processes.isEmpty
    }

    private func signal(_ proc: Process, force: Bool) {
        let pid = proc.processIdentifier
        guard pid > 0 else { return }
        if force {
            // SIGKILL — child does not get a chance to flush stdout or clean
            // up. Use when SIGTERM was ignored.
            kill(pid, SIGKILL)
        } else {
            proc.terminate() // sends SIGTERM
        }
    }
}
