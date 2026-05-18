import Foundation

enum RunStatus: String, Codable, Hashable {
    case pending
    case running
    case completed
    case failed
    case cancelled
}

struct Run: Identifiable, Codable, Hashable {
    var id: UUID
    var projectID: UUID
    var cliToolID: UUID
    var cliName: String
    var roleID: UUID?
    var roleName: String
    var status: RunStatus
    var promptPreview: String
    var stdoutText: String
    var stderrText: String
    var exitCode: Int32?
    var startedAt: Date?
    var finishedAt: Date?
    var durationSeconds: Double?
    var errorMessage: String?
    var resultIdeaID: UUID?

    static func newPending(projectID: UUID, cliTool: CLITool, role: Role) -> Run {
        Run(
            id: UUID(),
            projectID: projectID,
            cliToolID: cliTool.id,
            cliName: cliTool.name,
            roleID: role.id,
            roleName: role.name,
            status: .pending,
            promptPreview: "",
            stdoutText: "",
            stderrText: "",
            exitCode: nil,
            startedAt: nil,
            finishedAt: nil,
            durationSeconds: nil,
            errorMessage: nil,
            resultIdeaID: nil
        )
    }
}
