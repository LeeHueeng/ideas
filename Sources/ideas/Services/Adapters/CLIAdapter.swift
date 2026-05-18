import Foundation

struct CLIExecutionRequest {
    let tool: CLITool
    let prompt: String
    let timeout: TimeInterval
    let workingDirectory: URL?
}

struct CLIExecutionResult {
    let stdout: String
    let stderr: String
    let exitCode: Int32
    let duration: TimeInterval
    let cancelled: Bool
    let timedOut: Bool
    let launchError: String?
}

protocol CLIAdapter {
    /// Prepare the argv for a request. Adapters can substitute placeholders.
    func arguments(for request: CLIExecutionRequest) -> [String]
    /// Decide whether to pass prompt via stdin or as final argv element.
    func usesStdin(for request: CLIExecutionRequest) -> Bool
    /// Final post-processing hook, e.g. unwrap envelopes; default is no-op.
    func postProcess(stdout: String, stderr: String) -> String
}

extension CLIAdapter {
    func postProcess(stdout: String, stderr: String) -> String { stdout }
}

struct ClaudeAdapter: CLIAdapter {
    func arguments(for request: CLIExecutionRequest) -> [String] {
        var args: [String] = []
        if let model = request.tool.model?.trimmingCharacters(in: .whitespaces), !model.isEmpty {
            args.append("--model")
            args.append(model)
        }
        args.append(contentsOf: request.tool.arguments)
        if !usesStdin(for: request) {
            args.append(request.prompt)
        }
        return args
    }
    func usesStdin(for request: CLIExecutionRequest) -> Bool {
        request.tool.inputMode == .stdin
    }
}

struct CodexAdapter: CLIAdapter {
    func arguments(for request: CLIExecutionRequest) -> [String] {
        var args = request.tool.arguments
        if let model = request.tool.model?.trimmingCharacters(in: .whitespaces), !model.isEmpty {
            // Inject --model right after the `exec` subcommand if present.
            if let execIdx = args.firstIndex(of: "exec") {
                args.insert(contentsOf: ["--model", model], at: execIdx + 1)
            } else {
                args.insert(contentsOf: ["--model", model], at: 0)
            }
        }
        if !usesStdin(for: request) {
            args.append(request.prompt)
        }
        return args
    }
    func usesStdin(for request: CLIExecutionRequest) -> Bool {
        request.tool.inputMode == .stdin
    }
}

struct GeminiAdapter: CLIAdapter {
    func arguments(for request: CLIExecutionRequest) -> [String] {
        var args: [String] = []
        if let model = request.tool.model?.trimmingCharacters(in: .whitespaces), !model.isEmpty {
            args.append("-m")
            args.append(model)
        }
        args.append(contentsOf: request.tool.arguments)
        if !usesStdin(for: request) {
            args.append(request.prompt)
        }
        return args
    }
    func usesStdin(for request: CLIExecutionRequest) -> Bool {
        request.tool.inputMode == .stdin
    }
}

struct CustomCLIAdapter: CLIAdapter {
    func arguments(for request: CLIExecutionRequest) -> [String] {
        // Custom adapters may reference {PROMPT} as a placeholder.
        var resolved: [String] = []
        var replaced = false
        for arg in request.tool.arguments {
            if arg.contains("{PROMPT}") {
                resolved.append(arg.replacingOccurrences(of: "{PROMPT}", with: request.prompt))
                replaced = true
            } else {
                resolved.append(arg)
            }
        }
        if !replaced && !usesStdin(for: request) {
            resolved.append(request.prompt)
        }
        return resolved
    }
    func usesStdin(for request: CLIExecutionRequest) -> Bool {
        request.tool.inputMode == .stdin
    }
}

enum CLIAdapterFactory {
    static func adapter(for kind: CLIKind) -> CLIAdapter {
        switch kind {
        case .claude: return ClaudeAdapter()
        case .codex: return CodexAdapter()
        case .gemini: return GeminiAdapter()
        case .custom: return CustomCLIAdapter()
        }
    }
}
