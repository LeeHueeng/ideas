import SwiftUI

struct CLISettingsSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss

    /// Diagnostics keyed by tool.id. nil means "not yet checked".
    @State private var diagnostics: [UUID: CLIDiagnostic] = [:]
    @State private var rescanning = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("CLI 도구 설정").font(.title2.weight(.semibold))
                Spacer()
                Button {
                    rescan()
                } label: {
                    if rescanning {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.small)
                            Text("재감지 중…")
                        }
                    } else {
                        Label("재감지", systemImage: "magnifyingglass")
                    }
                }
                .disabled(rescanning)
                Button("닫기") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            List {
                ForEach($appState.cliTools) { $tool in
                    CLIToolRow(
                        tool: $tool,
                        diagnostic: diagnostics[tool.id],
                        recheck: { id, t in
                            await refreshDiagnostic(id: id, tool: t)
                        }
                    )
                }
                .onDelete { offsets in
                    let removedIDs = offsets.map { appState.cliTools[$0].id }
                    appState.cliTools.remove(atOffsets: offsets)
                    for id in removedIDs { diagnostics.removeValue(forKey: id) }
                    appState.saveCLITools()
                }
            }
            .frame(minHeight: 320)

            HStack {
                Button {
                    appState.cliTools.append(CLITool.customTemplate())
                    appState.saveCLITools()
                } label: {
                    Label("커스텀 CLI 추가", systemImage: "plus.circle")
                }
                Spacer()
                Button("저장") {
                    appState.saveCLITools()
                    dismiss()
                }
                .buttonStyle(PrimaryActionButtonStyle())
            }
            .padding(16)
        }
        .task {
            await refreshAllDiagnostics()
        }
    }

    private func refreshAllDiagnostics() async {
        let registry = appState.cliRegistry
        let tools = appState.cliTools
        for tool in tools {
            let d = await registry.diagnoseAsync(tool)
            diagnostics[tool.id] = d
        }
    }

    private func refreshDiagnostic(id: UUID, tool: CLITool) async {
        let d = await appState.cliRegistry.diagnoseAsync(tool)
        diagnostics[id] = d
    }

    private func rescan() {
        rescanning = true
        Task {
            let detected = await CLIRegistry.detectInstalledToolsAsync()
            await MainActor.run {
                var merged = appState.cliTools
                for d in detected {
                    if let idx = merged.firstIndex(where: { $0.kind == d.kind && $0.kind != .custom }) {
                        merged[idx].command = d.command
                        merged[idx].detected = d.detected
                    } else if !merged.contains(where: { $0.kind == d.kind }) {
                        merged.append(d)
                    }
                }
                appState.cliTools = merged
                appState.saveCLITools()
            }
            await refreshAllDiagnostics()
            await MainActor.run { rescanning = false }
        }
    }
}

private struct CLIToolRow: View {
    @Binding var tool: CLITool
    let diagnostic: CLIDiagnostic?
    let recheck: (UUID, CLITool) async -> Void
    @EnvironmentObject var appState: AppState
    @State private var commandDraft: String = ""
    @State private var argsDraft: String = ""
    @State private var modelDraft: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle(isOn: $tool.isEnabled) { Text("") }.labelsHidden()
                TextField("이름", text: $tool.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                Picker("종류", selection: $tool.kind) {
                    ForEach(CLIKind.allCases) { k in
                        Text(k.displayName).tag(k)
                    }
                }
                .labelsHidden()
                .frame(width: 160)
                Spacer()
                diagnosticBadge
            }

            HStack {
                Text("실행 경로").font(.caption).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
                TextField("/opt/homebrew/bin/claude", text: $commandDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitCommand() }
            }

            HStack {
                Text("프롬프트 전달").font(.caption).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
                Picker("", selection: $tool.inputMode) {
                    ForEach(CLIInputMode.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .labelsHidden()
                Spacer()
            }
            Text(inputModeExplanation)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.leading, 76)

            HStack {
                Text("추가 인자").font(.caption).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
                TextField("예: -p --output-format json", text: $argsDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitArgs() }
            }

            if tool.kind != .custom {
                HStack {
                    Text("모델").font(.caption).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
                    TextField("기본값 사용 (비워두기)", text: $modelDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commitModel() }
                    Menu("프리셋") {
                        Button("(기본값 사용)") {
                            modelDraft = ""
                            commitModel()
                        }
                        Divider()
                        ForEach(tool.kind.modelPresets, id: \.self) { preset in
                            Button(preset) {
                                modelDraft = preset
                                commitModel()
                            }
                        }
                    }
                    .frame(width: 80)
                }
                Text(modelExplanation)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 76)
            }

            if !tool.notes.isEmpty {
                Text(tool.notes).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .onAppear {
            commandDraft = tool.command
            argsDraft = tool.arguments.joined(separator: " ")
            modelDraft = tool.model ?? ""
        }
        .onChange(of: tool.id) { _, _ in
            // Tool replaced (e.g., by rescan) — refresh drafts.
            commandDraft = tool.command
            argsDraft = tool.arguments.joined(separator: " ")
            modelDraft = tool.model ?? ""
        }
    }

    private var inputModeExplanation: String {
        switch tool.inputMode {
        case .stdin:
            return "프롬프트를 표준입력으로 흘려보냅니다. 긴 공고문에 안전합니다. (대부분의 CLI 권장)"
        case .argument:
            return "프롬프트를 마지막 명령줄 인자로 붙입니다. 짧은 프롬프트나 셸이 길이 제한이 없을 때 사용합니다."
        }
    }

    private var modelExplanation: String {
        switch tool.kind {
        case .claude:
            return "Claude Code의 --model 플래그로 전달됩니다. 비워두면 CLI 기본 모델을 사용."
        case .codex:
            return "Codex exec --model 플래그로 전달됩니다. 비워두면 CLI 기본 모델."
        case .gemini:
            return "Gemini -m 플래그로 전달됩니다."
        case .custom:
            return ""
        }
    }

    @ViewBuilder
    private var diagnosticBadge: some View {
        if let diagnostic {
            if diagnostic.installed && diagnostic.executable {
                Label(diagnostic.note, systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green).font(.caption)
            } else {
                Label(diagnostic.note, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.caption)
            }
        } else {
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("확인 중…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func commitCommand() {
        tool.command = commandDraft
        appState.saveCLITools()
        let id = tool.id
        let snapshot = tool
        Task { await recheck(id, snapshot) }
    }

    private func commitArgs() {
        tool.arguments = argsDraft.split(separator: " ").map(String.init)
        appState.saveCLITools()
    }

    private func commitModel() {
        let trimmed = modelDraft.trimmingCharacters(in: .whitespaces)
        tool.model = trimmed.isEmpty ? nil : trimmed
        appState.saveCLITools()
    }
}

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    var body: some View {
        TabView {
            CLISettingsSheet()
                .tabItem { Label("CLI", systemImage: "terminal") }
            RolesSettingsView()
                .tabItem { Label("역할", systemImage: "person.3") }
        }
        .frame(width: 720, height: 480)
    }
}

private struct RolesSettingsView: View {
    @EnvironmentObject var appState: AppState
    var body: some View {
        VStack(alignment: .leading) {
            Text("역할 템플릿").font(.title3.weight(.semibold)).padding()
            List {
                ForEach($appState.roles) { $role in
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("이름", text: $role.name)
                            .textFieldStyle(.roundedBorder)
                        TextField("목적", text: $role.purpose)
                            .textFieldStyle(.roundedBorder)
                        TextField("지시", text: $role.instruction, axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.roundedBorder)
                    }
                    .padding(.vertical, 4)
                }
            }
            HStack {
                Button("역할 추가") {
                    appState.roles.append(Role(
                        id: UUID(), name: "새 역할", purpose: "",
                        instruction: "특정 관점으로 아이디어를 제안하라.",
                        isBuiltIn: false
                    ))
                }
                Spacer()
            }
            .padding()
        }
    }
}
