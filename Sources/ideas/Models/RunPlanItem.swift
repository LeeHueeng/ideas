import Foundation

struct RunPlanItem: Identifiable, Hashable {
    let id = UUID()
    var cliTool: CLITool
    var role: Role
    var enabled: Bool = true
}
