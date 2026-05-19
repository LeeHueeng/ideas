import SwiftUI

/// Modal that picks which judges (Roles) + CLI evaluate a given draft, plus
/// lets the user tweak the criteria list. Triggers parallel evaluation on
/// confirm.
struct JudgePickerSheet: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var dashboard: ProjectDashboardModel
    @Environment(\.dismiss) private var dismiss

    let draft: FinalDraft

    @State private var selectedToolID: UUID?
    @State private var selectedRoleIDs: Set<UUID> = []
    @State private var editingCriteria: Bool = false
    @State private var newCriterion: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()
            criteriaSection
            Divider()
            judgesSection
            Divider()
            cliSection
            footer
        }
        .padding(20)
        .frame(width: 620)
        .onAppear {
            if selectedToolID == nil {
                selectedToolID = appState.cliTools.first(where: { $0.isEnabled })?.id
                    ?? appState.cliTools.first?.id
            }
            if selectedRoleIDs.isEmpty {
                // Default: pre-pick 심사위원 관점 if it exists, otherwise first 3.
                let judgeRole = appState.roles.first(where: { $0.name.contains("심사위원") })
                if let judgeRole {
                    selectedRoleIDs = [judgeRole.id]
                } else {
                    selectedRoleIDs = Set(appState.roles.prefix(3).map { $0.id })
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("기획서 평가")
                .font(.title3.weight(.semibold))
            Text("선택한 심사위원 \(selectedRoleIDs.count)명이 \"\(draft.ideaTitle)\" 초안을 동시에 채점합니다. 결과는 평가 탭에 누적됩니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var criteriaSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("평가 항목").font(.subheadline.weight(.semibold))
                Spacer()
                Button(editingCriteria ? "완료" : "편집") {
                    editingCriteria.toggle()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            if editingCriteria {
                ForEach(Array(dashboard.project.judgeCriteria.enumerated()), id: \.offset) { idx, item in
                    HStack(spacing: 6) {
                        TextField("", text: Binding(
                            get: { dashboard.project.judgeCriteria[idx] },
                            set: { dashboard.project.judgeCriteria[idx] = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        Button(role: .destructive) {
                            dashboard.project.judgeCriteria.remove(at: idx)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack(spacing: 6) {
                    TextField("새 항목 (예: 시장성)", text: $newCriterion)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .onSubmit(addCriterion)
                    Button {
                        addCriterion()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(newCriterion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                FlowHStack(spacing: 6) {
                    ForEach(dashboard.project.judgeCriteria, id: \.self) { item in
                        Text(item)
                            .font(.caption)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
    }

    private var judgesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("심사위원 관점").font(.subheadline.weight(.semibold))
                Spacer()
                Button("전체 선택") {
                    selectedRoleIDs = Set(appState.roles.map { $0.id })
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                Button("전체 해제") {
                    selectedRoleIDs.removeAll()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 320), spacing: 6)], spacing: 6) {
                    ForEach(appState.roles) { role in
                        roleToggleCard(role)
                    }
                }
            }
            .frame(maxHeight: 220)
        }
    }

    private func roleToggleCard(_ role: Role) -> some View {
        let isOn = selectedRoleIDs.contains(role.id)
        return Button {
            if isOn { selectedRoleIDs.remove(role.id) } else { selectedRoleIDs.insert(role.id) }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(role.name).font(.callout.weight(.medium))
                    Text(role.purpose).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isOn ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isOn ? Color.accentColor.opacity(0.4) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var cliSection: some View {
        HStack {
            Text("CLI").font(.subheadline).frame(width: 60, alignment: .leading)
            Picker("", selection: Binding(
                get: { selectedToolID ?? UUID() },
                set: { selectedToolID = $0 }
            )) {
                ForEach(appState.cliTools) { tool in
                    HStack {
                        Image(systemName: tool.detected ? "checkmark.seal" : "questionmark.circle")
                        Text(tool.name)
                    }.tag(tool.id)
                }
            }
            .labelsHidden()
        }
    }

    private var footer: some View {
        HStack {
            Button("취소") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button {
                runEvaluation()
            } label: {
                Label("\(selectedRoleIDs.count)명 평가 실행", systemImage: "gavel")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .disabled(selectedToolID == nil || selectedRoleIDs.isEmpty || dashboard.project.judgeCriteria.isEmpty)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func addCriterion() {
        let trimmed = newCriterion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dashboard.project.judgeCriteria.append(trimmed)
        newCriterion = ""
    }

    private func runEvaluation() {
        guard let toolID = selectedToolID,
              let tool = appState.cliTools.first(where: { $0.id == toolID }) else { return }
        let judges = appState.roles.filter { selectedRoleIDs.contains($0.id) }
        let draftSnapshot = draft
        Task {
            await dashboard.evaluateDraftParallel(draft: draftSnapshot, judges: judges, tool: tool)
        }
        dismiss()
    }
}
