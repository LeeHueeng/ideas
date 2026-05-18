import SwiftUI

/// Always-visible bar that surfaces every LLM task currently running across
/// the project (idea generation, combine, final draft, announcement parsing,
/// wiki updates). Hidden when no tasks are active.
struct LLMActivityBanner: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @State private var expanded: Bool = false
    @State private var confirmKill: Bool = false

    /// Live CLI runs from the orchestrator — the parallel idea generation jobs
    /// register here so the user can drill in and see what each CLI is
    /// currently emitting.
    private var liveRuns: [Run] {
        dashboard.orchestrator.activeRuns.filter { $0.status == .running }
    }

    var body: some View {
        let ops = dashboard.activeOperations
        let runs = liveRuns
        if ops.isEmpty && runs.isEmpty {
            EmptyView()
        } else {
            VStack(spacing: 0) {
                header(ops: ops, runs: runs)
                if expanded {
                    Divider().opacity(0.6)
                    expandedDetail(ops: ops, runs: runs)
                }
            }
            .background(
                LinearGradient(
                    colors: [Color.accentColor.opacity(0.18), Color.accentColor.opacity(0.10)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .overlay(
                Rectangle()
                    .frame(height: 0.5)
                    .foregroundStyle(Color.accentColor.opacity(0.5)),
                alignment: .bottom
            )
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func header(ops: [ActiveOperation], runs: [Run]) -> some View {
        let totalCount = ops.count + runs.count
        return HStack(spacing: 12) {
            PulsingDot()
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("LLM 실행 중")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("·").foregroundStyle(.secondary)
                    if let primary = ops.first {
                        Text(primary.kind)
                            .font(.caption.weight(.medium))
                        if !primary.detail.isEmpty {
                            Text("(\(primary.detail))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    } else if let first = runs.first {
                        Text(first.cliName)
                            .font(.caption.weight(.medium))
                        Text("· \(first.roleName)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if totalCount > 1 {
                        Text("· \(totalCount)개")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let primary = ops.first {
                        TimelineView(.periodic(from: primary.startedAt, by: 0.5)) { _ in
                            Text(elapsed(primary.startedAt))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } else if let firstStart = runs.first?.startedAt {
                        TimelineView(.periodic(from: firstStart, by: 0.5)) { _ in
                            Text(elapsed(firstStart))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            if let primary = ops.first, let target = primary.targetTab {
                Button {
                    dashboard.tab = target
                } label: {
                    Label("작업 보기", systemImage: "arrow.right.circle")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            } else if !runs.isEmpty {
                Button {
                    dashboard.tab = .run
                } label: {
                    Label("실행 탭", systemImage: "arrow.right.circle")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
            stopAllControl
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                    Text(expanded ? "접기" : "펼치기")
                        .font(.caption2)
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .confirmationDialog(
            "강제 중지하시겠습니까?",
            isPresented: $confirmKill,
            titleVisibility: .visible
        ) {
            Button("강제 중지 (SIGKILL)", role: .destructive) {
                dashboard.cancelAllCLI(force: true)
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("CLI가 출력 중인 내용은 사라지고, 위키 등의 파일은 중간 상태로 남을 수 있습니다.")
        }
    }

    /// Compact split button: primary action = graceful stop all,
    /// secondary (menu) = force kill via confirmation.
    private var stopAllControl: some View {
        Menu {
            Button {
                dashboard.cancelAllCLI(force: false)
            } label: {
                Label("중지 (SIGTERM)", systemImage: "stop.circle")
            }
            Button(role: .destructive) {
                confirmKill = true
            } label: {
                Label("강제 중지 (SIGKILL)", systemImage: "xmark.octagon.fill")
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "stop.fill")
                Text("중지")
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.red.opacity(0.18)))
            .foregroundStyle(.red)
        } primaryAction: {
            dashboard.cancelAllCLI(force: false)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("실행 중인 모든 CLI 중지. 메뉴로 강제 중지 선택 가능.")
    }

    @ViewBuilder
    private func expandedDetail(ops: [ActiveOperation], runs: [Run]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !ops.isEmpty {
                ForEach(ops) { op in
                    operationRow(op)
                }
            }
            if !runs.isEmpty {
                if !ops.isEmpty {
                    Divider().opacity(0.5).padding(.vertical, 2)
                }
                Text("CLI 실행 \(runs.count)개")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                ForEach(runs) { run in
                    RunActivityRow(
                        run: run,
                        onStop: { force in dashboard.cancelRun(run.id, force: force) }
                    )
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func operationRow(_ op: ActiveOperation) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "circle.dashed")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(op.kind).font(.caption.weight(.medium))
            if !op.cliName.isEmpty {
                Text("· \(op.cliName)").font(.caption2).foregroundStyle(.secondary)
            }
            if !op.detail.isEmpty {
                Text("(\(op.detail))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            TimelineView(.periodic(from: op.startedAt, by: 0.5)) { _ in
                Text(elapsed(op.startedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Menu {
                Button {
                    dashboard.cancelOperation(op.id, force: false)
                } label: {
                    Label("중지", systemImage: "stop.circle")
                }
                Button(role: .destructive) {
                    dashboard.cancelOperation(op.id, force: true)
                } label: {
                    Label("강제 중지", systemImage: "xmark.octagon.fill")
                }
            } label: {
                Image(systemName: "stop.circle")
                    .font(.caption)
                    .foregroundStyle(.red.opacity(0.85))
            } primaryAction: {
                dashboard.cancelOperation(op.id, force: false)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("이 작업 중지")
            if let target = op.targetTab {
                Button {
                    dashboard.tab = target
                } label: {
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func elapsed(_ from: Date) -> String {
        let s = Date().timeIntervalSince(from)
        if s < 60 {
            return String(format: "%.1fs", s)
        } else {
            let m = Int(s) / 60
            let r = Int(s) % 60
            return "\(m)m \(r)s"
        }
    }
}

/// Individual CLI run inside the expanded banner — shows live stdout tail and
/// elapsed time so users can see what each model is doing.
private struct RunActivityRow: View {
    let run: Run
    let onStop: (_ force: Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(run.cliName).font(.caption.weight(.medium))
                    Text("·").foregroundStyle(.secondary)
                    Text(run.roleName).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let started = run.startedAt {
                        TimelineView(.periodic(from: started, by: 0.5)) { _ in
                            Text(elapsed(started))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("\(run.stdoutText.utf8.count) B")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Menu {
                        Button {
                            onStop(false)
                        } label: {
                            Label("중지", systemImage: "stop.circle")
                        }
                        Button(role: .destructive) {
                            onStop(true)
                        } label: {
                            Label("강제 중지", systemImage: "xmark.octagon.fill")
                        }
                    } label: {
                        Image(systemName: "stop.circle")
                            .font(.caption)
                            .foregroundStyle(.red.opacity(0.85))
                    } primaryAction: {
                        onStop(false)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("이 CLI 중지")
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.25)))
    }

    private func elapsed(_ from: Date) -> String {
        let s = Date().timeIntervalSince(from)
        return String(format: "%.1fs", s)
    }
}

/// Subtle pulsing accent dot to draw the eye to the banner without being noisy.
private struct PulsingDot: View {
    @State private var on = false
    var body: some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(0.18))
                .frame(width: 18, height: 18)
                .scaleEffect(on ? 1.4 : 1.0)
                .opacity(on ? 0 : 1)
                .animation(.easeOut(duration: 1.0).repeatForever(autoreverses: false), value: on)
            Circle()
                .fill(Color.accentColor)
                .frame(width: 8, height: 8)
        }
        .onAppear { on = true }
    }
}
