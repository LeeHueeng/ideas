import SwiftUI
import UniformTypeIdentifiers

struct WikiView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @EnvironmentObject var appState: AppState

    @State private var selectedKind: WikiTaskKind = .bootstrap
    @State private var selectedToolID: UUID?
    @State private var selectedRoleID: UUID?
    @State private var freeformInstruction: String = ""
    @State private var isRunning = false
    @State private var showReferenceImporter = false
    @State private var noteName: String = "memo"
    @State private var noteText: String = ""
    @State private var renderMarkdown: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                taskPane
                browserPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fileImporter(isPresented: $showReferenceImporter,
                      allowedContentTypes: [
                          .pdf, .plainText, .text, .rtf,
                          UTType(filenameExtension: "md") ?? .plainText,
                          .image, .png, .jpeg, .heic, .tiff
                      ],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                for url in urls { dashboard.addReference(url: url) }
            case .failure(let error):
                dashboard.importErrorMessage = error.localizedDescription
            }
        }
        .onAppear {
            if selectedToolID == nil {
                selectedToolID = appState.cliTools.first(where: { $0.isEnabled })?.id ?? appState.cliTools.first?.id
            }
            if selectedRoleID == nil {
                selectedRoleID = appState.roles.first?.id
            }
            dashboard.refreshWikiSnapshot()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("아이디어 위키").font(.title2.weight(.semibold))
                Text("Karpathy LLM Wiki 패턴 — raw/ 자료를 CLI가 읽고 wiki/ 페이지를 지속적으로 키웁니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                dashboard.openWikiInFinder()
            } label: {
                Label("Finder에서 열기", systemImage: "folder")
            }
            Button {
                dashboard.refreshWikiSnapshot()
            } label: {
                Label("새로고침", systemImage: "arrow.clockwise")
            }
        }
        .padding(16)
    }

    private var taskPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                taskSection
                rawSection
                runsSection
            }
            .padding(16)
        }
        // Pinned width — prevents the task pane (or wiki list) from
        // stealing horizontal space from the content pane when the
        // selected page has long markdown.
        .frame(minWidth: 340, idealWidth: 380, maxWidth: 420, maxHeight: .infinity)
        .background(Color.secondary.opacity(0.04))
    }

    private var taskSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("작업", icon: "wand.and.stars")

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("종류").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    InfoPopoverButton(
                        title: selectedKind.displayName,
                        icon: selectedKind.iconName,
                        message: selectedKind.detailedExplanation
                    )
                }
                Picker("", selection: $selectedKind) {
                    ForEach(WikiTaskKind.allCases) { k in
                        Label(k.displayName, systemImage: k.iconName).tag(k)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                Text(selectedKind.defaultBriefing)
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if selectedKind == .freeform {
                VStack(alignment: .leading, spacing: 4) {
                    Text("자유 입력 지시문").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $freeformInstruction)
                        .font(.callout)
                        .frame(minHeight: 80)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.10)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18), lineWidth: 0.5))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("CLI").font(.caption).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { selectedToolID ?? UUID() }, set: { selectedToolID = $0 })) {
                    ForEach(appState.cliTools) { tool in
                        Text(tool.name).tag(tool.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("역할").font(.caption).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { selectedRoleID ?? UUID() }, set: { selectedRoleID = $0 })) {
                    Text("(선택 안 함)").tag(UUID())
                    ForEach(appState.roles) { role in
                        Text(role.name).tag(role.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            Button {
                runTask()
            } label: {
                HStack {
                    if isRunning {
                        ProgressView().controlSize(.small)
                        Text("실행 중…")
                    } else {
                        Image(systemName: "play.fill")
                        Text("위키 작업 실행")
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(isRunning || selectedToolID == nil)
            .buttonStyle(PrimaryActionButtonStyle())
            .controlSize(.large)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.12), lineWidth: 0.5))
    }

    private var rawSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                sectionTitle("raw 자료", icon: "tray.and.arrow.down")
                Spacer()
                InfoPopoverButton(
                    title: "raw 자료가 뭔가요?",
                    icon: "tray.and.arrow.down",
                    message: """
                    위키 작업을 돌릴 때 CLI가 읽는 입력 자료들이 들어있는 폴더입니다. 프로젝트 폴더 안의 `raw/` 디렉터리에 저장됩니다.

                    들어가는 것:
                    • raw/announcement.md — 공고문 본문
                    • raw/references/ — 업로드한 참고자료(PDF·TXT 등)
                    • raw/notes/ — 직접 적은 메모

                    위키 작업이 실행되면 CLI는 이 폴더의 내용을 읽고, 그 결과를 `wiki/` 폴더에 마크다운으로 정리해줍니다. raw가 풍부할수록 결과 위키 품질이 좋아집니다.
                    """
                )
            }

            HStack(spacing: 6) {
                Button {
                    showReferenceImporter = true
                } label: {
                    HStack {
                        Image(systemName: "doc.badge.plus")
                        Text("참고자료 파일 추가")
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                InfoPopoverButton(
                    title: "참고자료 파일",
                    icon: "doc.badge.plus",
                    message: """
                    PDF / TXT / MD / RTF 같은 외부 자료를 `raw/references/` 에 복사합니다.

                    예시:
                    • 작년 우승 사례 PDF
                    • 시장 조사 보고서
                    • 관련 논문이나 기사 텍스트

                    위키 작업이 돌 때 CLI가 이 폴더를 들여다보고 아이디어·심사 기준 분석에 반영합니다.
                    """
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("메모 작성").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    InfoPopoverButton(
                        title: "메모",
                        icon: "square.and.pencil",
                        message: """
                        머릿속에 떠오른 메모를 마크다운 파일로 `raw/notes/` 에 저장합니다.

                        예시:
                        • 회의에서 나온 키워드 모음
                        • 한 줄로 적은 아이디어 씨앗
                        • 심사위원 출신·성향 추측

                        참고자료처럼 다음 위키 작업 실행 때 CLI 입력으로 같이 들어갑니다. 굳이 정돈된 글일 필요는 없습니다.
                        """
                    )
                }
                TextField("파일명 (예: meeting-notes)", text: $noteName)
                    .textFieldStyle(.roundedBorder)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $noteText)
                        .font(.callout)
                        .frame(minHeight: 100)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.10)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18), lineWidth: 0.5))
                    if noteText.isEmpty {
                        Text("여기에 메모를 적으면 raw/<파일명>.md 로 저장됩니다.")
                            .font(.caption).foregroundStyle(.tertiary)
                            .padding(.horizontal, 12).padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                }
                Button {
                    let name = noteName.isEmpty ? "memo" : noteName
                    dashboard.addNote(name: name, text: noteText)
                    noteText = ""
                } label: {
                    HStack {
                        Image(systemName: "square.and.arrow.down")
                        Text("메모 저장")
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(noteText.isEmpty)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.12), lineWidth: 0.5))
    }

    private var runsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("최근 위키 실행", icon: "clock.arrow.circlepath")
            if dashboard.wikiOrchestrator.wikiRuns.isEmpty {
                Text("아직 실행 기록이 없습니다.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                ForEach(dashboard.wikiOrchestrator.wikiRuns) { run in
                    WikiRunRow(run: run)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.12), lineWidth: 0.5))
    }

    private func sectionTitle(_ text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(.tint)
            Text(text).font(.subheadline.weight(.semibold))
        }
    }

    private var browserPane: some View {
        HSplitView {
            wikiList
            wikiContent
        }
        .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var wikiList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(WikiSection.allCases) { section in
                    let pages = dashboard.wikiSnapshot.pages(in: section)
                    if !pages.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                                .padding(.bottom, 2)
                            ForEach(pages) { page in
                                Button {
                                    dashboard.selectedWikiPageID = page.id
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "doc.text")
                                            .foregroundStyle(.secondary)
                                        Text(page.title)
                                            .lineLimit(1)
                                            .foregroundStyle(.primary)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(dashboard.selectedWikiPageID == page.id ? Color.accentColor.opacity(0.18) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                if dashboard.wikiSnapshot.pages.isEmpty || (dashboard.wikiSnapshot.pages.count == 1 && dashboard.wikiSnapshot.pages.first?.section == .index) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "books.vertical")
                            .font(.system(size: 32))
                            .foregroundStyle(.tint)
                        Text("아직 위키가 비었어요").font(.subheadline.weight(.medium))
                        Text("왼쪽 \"위키 작업 실행\"으로 부트스트랩을 돌리면 `wiki/` 폴더에 마크다운 페이지가 만들어집니다.")
                            .font(.caption2).foregroundStyle(.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
                }
            }
            .padding(12)
        }
        .frame(minWidth: 220, idealWidth: 240, maxWidth: 300, maxHeight: .infinity)
    }

    private var wikiContent: some View {
        Group {
            if let id = dashboard.selectedWikiPageID,
               let page = dashboard.wikiSnapshot.pages.first(where: { $0.id == id }) {
                VStack(spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(page.title).font(.title3.weight(.semibold))
                            Text(page.relativePath)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $renderMarkdown) {
                            Image(systemName: "doc.richtext").tag(true)
                            Image(systemName: "chevron.left.forwardslash.chevron.right").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 90)
                        .help(renderMarkdown ? "원문 보기" : "렌더링 보기")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    Divider()
                    ScrollView {
                        Group {
                            if renderMarkdown {
                                MarkdownView(text: page.contents)
                            } else {
                                Text(page.contents)
                                    .font(.system(.body, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(16)
                    }
                }
            } else {
                ContentUnavailableView("페이지를 선택하세요", systemImage: "doc.text")
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
    }

    private func runTask() {
        guard let toolID = selectedToolID,
              let tool = appState.cliTools.first(where: { $0.id == toolID }) else { return }
        let role = appState.roles.first(where: { $0.id == selectedRoleID })
        isRunning = true
        Task {
            await dashboard.runWikiTask(selectedKind, tool: tool, role: role, instruction: freeformInstruction)
            isRunning = false
        }
    }
}

private struct WikiRunRow: View {
    let run: WikiRun
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                statusIcon
                Text(run.kind.displayName).font(.caption.weight(.medium))
                Spacer()
                if let dur = run.durationSeconds {
                    Text(String(format: "%.1fs", dur)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if !run.changedFiles.isEmpty {
                Text("\(run.changedFiles.count) files: \(run.changedFiles.prefix(3).joined(separator: ", "))")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            if let err = run.errorMessage {
                Text(err).font(.caption2).foregroundStyle(.red).lineLimit(2)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
    }
    @ViewBuilder
    private var statusIcon: some View {
        switch run.status {
        case .running: ProgressView().controlSize(.small)
        case .completed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        case .pending: Image(systemName: "clock").foregroundStyle(.secondary)
        }
    }
}
