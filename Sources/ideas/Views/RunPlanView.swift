import SwiftUI

struct RunPlanView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @EnvironmentObject var appState: AppState
    @State private var isExecuting = false
    @State private var notesExpanded: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            notesSection
            Divider()
            HSplitView {
                planList
                runMonitor
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            // 노트가 이미 있으면 펼친 상태로 시작 — 사용자가 보고 인지하도록.
            notesExpanded = !dashboard.project.runNotes.isEmpty
        }
    }

    /// Always-visible disclosure with a free-form direction memo. Embedded
    /// into every idea / combine / draft prompt as a [방향성·참고사항] block
    /// so the user doesn't have to repeat "광고 서비스를 붙이고 싶어" 같은
    /// 맥락을 매번 메모/공고문에 끼워 넣을 필요가 없다.
    private var notesSection: some View {
        DisclosureGroup(isExpanded: $notesExpanded) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $dashboard.project.runNotes)
                    .font(.callout)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 70, maxHeight: 130)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18), lineWidth: 0.5))
                if dashboard.project.runNotes.isEmpty {
                    Text(notesPlaceholder)
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb.fill")
                    .foregroundStyle(.tint)
                Text("방향성 · 참고사항")
                    .font(.subheadline.weight(.semibold))
                if !dashboard.project.runNotes.isEmpty {
                    Text("(\(dashboard.project.runNotes.utf8.count) B)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if !dashboard.project.runNotes.isEmpty && !notesExpanded {
                    Text(dashboard.project.runNotes
                            .replacingOccurrences(of: "\n", with: " ")
                            .prefix(60))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .help("여기 적은 내용은 아이디어 생성·조합·기획서 작성 프롬프트에 모두 자동으로 들어갑니다.")
    }

    private let notesPlaceholder: String = """
    예시:
    - 광고 서비스를 붙이고 싶어요 (수익 모델 = B2C 무료 + B2B 광고)
    - Swift / SwiftUI로 구현 가능해야 함
    - 한국 시장 우선, 글로벌은 다음 단계
    - "1주 안에 MVP" 같은 시간 제약
    - "심사위원이 의료 비전공" 같은 발표 맥락

    아이디어 생성·조합·기획서 작성에 모두 자동으로 반영됩니다.
    """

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
            .buttonStyle(PrimaryActionButtonStyle())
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
                        RunRow(run: run)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
            }

            // Logs intentionally hidden — the streamed stdout contained the
            // full prompt context, which the user didn't want visible in this
            // monitor. Errors stay because they're user-actionable.
            if let err = run.errorMessage {
                Text(err).font(.caption).foregroundStyle(.red).lineLimit(2)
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

