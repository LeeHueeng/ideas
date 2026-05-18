import SwiftUI

struct RunPlanView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @EnvironmentObject var appState: AppState
    @State private var isExecuting = false
    @State private var expandedRunIDs: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                planList
                runMonitor
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("실행 계획")
                    .font(.title2.weight(.semibold))
                Text("선택한 CLI와 역할 조합을 병렬로 실행합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Stepper(value: $dashboard.orchestrator.ideaTimeout, in: 30...900, step: 30) {
                Text("타임아웃 \(Int(dashboard.orchestrator.ideaTimeout))s")
                    .font(.caption.monospacedDigit())
            }
            .frame(width: 200)
            Button {
                dashboard.addPlanItem()
            } label: {
                Label("작업 추가", systemImage: "plus")
            }
            Button {
                isExecuting = true
                expandedRunIDs.removeAll()
                Task {
                    await dashboard.executePlan()
                    isExecuting = false
                }
            } label: {
                if isExecuting {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.small)
                        Text("실행 중…")
                    }
                } else {
                    Label("실행", systemImage: "play.fill")
                }
            }
            .disabled(isExecuting)
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
    }

    private var planList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("CLI × 역할")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("\(dashboard.planItems.filter(\.enabled).count) / \(dashboard.planItems.count) 활성")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach($dashboard.planItems) { $item in
                        PlanRow(item: $item) {
                            dashboard.removePlanItem(item)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .frame(minWidth: 420)
        .background(Color.secondary.opacity(0.04))
    }

    private var runMonitor: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("실행 모니터")
                    .font(.subheadline.weight(.medium))
                Spacer()
                if !dashboard.statusMessage.isEmpty {
                    Text(dashboard.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(dashboard.orchestrator.activeRuns) { run in
                        RunRow(
                            run: run,
                            isExpanded: expandedRunIDs.contains(run.id),
                            onToggle: {
                                if expandedRunIDs.contains(run.id) {
                                    expandedRunIDs.remove(run.id)
                                } else {
                                    expandedRunIDs.insert(run.id)
                                }
                            }
                        )
                    }
                    if dashboard.orchestrator.activeRuns.isEmpty {
                        Text("아직 실행 결과가 없습니다.")
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                }
                .padding(12)
            }
        }
        .frame(minWidth: 380)
    }
}

private struct PlanRow: View {
    @Binding var item: RunPlanItem
    var onDelete: () -> Void
    @EnvironmentObject var appState: AppState

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: $item.enabled)
                .toggleStyle(.checkbox)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 6) {
                Picker("CLI", selection: Binding(get: { item.cliTool.id }, set: { newID in
                    if let tool = appState.cliTools.first(where: { $0.id == newID }) {
                        item.cliTool = tool
                    }
                })) {
                    ForEach(appState.cliTools) { tool in
                        HStack {
                            Image(systemName: tool.detected ? "checkmark.seal" : "questionmark.circle")
                                .foregroundStyle(tool.detected ? .green : .secondary)
                            Text("\(tool.name)")
                        }.tag(tool.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Picker("역할", selection: Binding(get: { item.role.id }, set: { newID in
                    if let r = appState.roles.first(where: { $0.id == newID }) {
                        item.role = r
                    }
                })) {
                    ForEach(appState.roles) { r in
                        Text(r.name).tag(r.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Text(item.role.instruction)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button(role: .destructive) {
                onDelete()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.secondary.opacity(0.08))
        )
    }
}

private struct RunRow: View {
    let run: Run
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 8) {
                    statusIcon
                    Text(run.cliName)
                        .font(.subheadline.weight(.medium))
                    Text("·")
                    Text(run.roleName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let dur = run.durationSeconds {
                        Text(String(format: "%.1fs", dur))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if run.status == .running, let started = run.startedAt {
                        TimelineView(.periodic(from: started, by: 0.5)) { _ in
                            Text(String(format: "%.1fs", Date().timeIntervalSince(started)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if run.status == .running {
                        Text("\(run.stdoutText.utf8.count) B")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let err = run.errorMessage {
                Text(err).font(.caption).foregroundStyle(.red).lineLimit(2)
            } else if !isExpanded && !run.stdoutText.isEmpty {
                Text(run.stdoutText.suffix(160))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if isExpanded {
                LiveLogPane(run: run)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.secondary.opacity(0.06))
        )
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch run.status {
        case .pending:
            Image(systemName: "clock").foregroundStyle(.secondary)
        case .running:
            ProgressView().controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "stop.circle").foregroundStyle(.secondary)
        }
    }
}

private struct LiveLogPane: View {
    let run: Run
    @State private var showStderr = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("실시간 로그")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(displayedText.utf8.count) B")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                Picker("", selection: $showStderr) {
                    Text("stdout").tag(false)
                    Text("stderr").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }
            // Read-only NSTextView wrapper — virtualizes glyph layout so a
            // 200 KB streaming log doesn't relayout from scratch on every
            // chunk like `Text(...).textSelection(.enabled)` did.
            ScrollableTextView(
                text: displayedText.isEmpty ? "(아직 출력 없음)" : displayedText,
                font: .monospacedSystemFont(ofSize: 11, weight: .regular),
                autoScrollToBottom: true
            )
            .frame(minHeight: 120, maxHeight: 280)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.black.opacity(0.06))
            )
        }
        .padding(.top, 4)
    }

    private var displayedText: String {
        showStderr ? run.stderrText : run.stdoutText
    }
}
