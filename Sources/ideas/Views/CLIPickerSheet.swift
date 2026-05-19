import SwiftUI

/// Reusable sheet: pick a CLI tool (+ optional role override) and run an
/// async action. Used by the Announcement LLM-interpret and Final Draft
/// generators (anywhere we need the user to choose which LLM to run).
struct CLIPickerSheet: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var appState: AppState

    let title: String
    let subtitle: String
    let confirmLabel: String
    /// `role` is nil when the user picks "(없음)".
    let action: (_ tool: CLITool, _ role: Role?) -> Void

    @State private var selectedToolID: UUID?
    @State private var selectedRoleID: UUID?
    @State private var includeRole: Bool = false

    private let noRoleSentinel = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            pickers
            HStack {
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    runAction()
                } label: {
                    Label(confirmLabel, systemImage: "play.fill")
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(selectedToolID == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 440, idealWidth: 500)
        .onAppear {
            if selectedToolID == nil {
                selectedToolID = appState.cliTools.first(where: { $0.isEnabled })?.id
                    ?? appState.cliTools.first?.id
            }
        }
    }

    private var pickers: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("CLI").frame(width: 60, alignment: .leading).font(.subheadline)
                Picker("", selection: Binding(
                    get: { selectedToolID ?? UUID() },
                    set: { selectedToolID = $0 }
                )) {
                    ForEach(appState.cliTools) { tool in
                        HStack {
                            Image(systemName: tool.detected ? "checkmark.seal" : "questionmark.circle")
                            Text(tool.name)
                            if let model = tool.model, !model.isEmpty {
                                Text("· \(model)").foregroundStyle(.secondary)
                            }
                        }
                        .tag(tool.id)
                    }
                }
                .labelsHidden()
            }

            // Live preview of the model + args that will actually run.
            if let id = selectedToolID,
               let tool = appState.cliTools.first(where: { $0.id == id }) {
                HStack(spacing: 6) {
                    Text("모델").frame(width: 60, alignment: .leading).font(.caption).foregroundStyle(.secondary)
                    Text(tool.model?.isEmpty == false ? tool.model! : "(CLI 기본값)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text("인자").frame(width: 60, alignment: .leading).font(.caption).foregroundStyle(.secondary)
                    Text(tool.arguments.joined(separator: " "))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }

            Toggle("관점(역할) 지정", isOn: $includeRole)
                .toggleStyle(.checkbox)

            if includeRole {
                HStack(alignment: .top) {
                    Text("관점").frame(width: 60, alignment: .leading).font(.subheadline)
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("", selection: Binding(
                            get: { selectedRoleID ?? noRoleSentinel },
                            set: { selectedRoleID = $0 == noRoleSentinel ? nil : $0 }
                        )) {
                            Text("(역할 없음)").tag(noRoleSentinel)
                            Divider()
                            ForEach(appState.roles) { role in
                                Text(role.name).tag(role.id)
                            }
                        }
                        .labelsHidden()

                        if let id = selectedRoleID,
                           let role = appState.roles.first(where: { $0.id == id }) {
                            Text(role.instruction)
                                .font(.caption2).foregroundStyle(.tertiary)
                                .lineLimit(3)
                        }
                    }
                }
            }
        }
    }

    private func runAction() {
        guard let toolID = selectedToolID,
              let tool = appState.cliTools.first(where: { $0.id == toolID }) else { return }
        let role = includeRole ? appState.roles.first(where: { $0.id == selectedRoleID }) : nil
        action(tool, role)
        dismiss()
    }
}
