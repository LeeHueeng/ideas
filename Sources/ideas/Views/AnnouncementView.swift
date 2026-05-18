import SwiftUI
import UniformTypeIdentifiers

struct AnnouncementView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @EnvironmentObject var appState: AppState
    @State private var showingImporter = false
    @State private var showingInterpretSheet = false
    @State private var interpreting = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                rawTextPane
                fieldsPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.pdf, .plainText, .text, .rtf, UTType(filenameExtension: "md") ?? .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { dashboard.importAnnouncement(url: url) }
            case .failure(let error):
                dashboard.importErrorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $showingInterpretSheet) {
            CLIPickerSheet(
                title: "공고문 LLM 해석",
                subtitle: "선택한 CLI가 원본 텍스트를 읽고 대회명·심사 기준 등 필드를 자동으로 채워줍니다.",
                confirmLabel: "해석 실행"
            ) { tool, _ in
                interpreting = true
                Task {
                    await dashboard.interpretAnnouncement(with: tool)
                    interpreting = false
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading) {
                Text("공고문")
                    .font(.title2.weight(.semibold))
                if interpreting {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.small)
                        Text("LLM이 공고문 해석 중…").font(.caption).foregroundStyle(.secondary)
                    }
                } else if let err = dashboard.importErrorMessage {
                    Text(err).font(.caption).foregroundStyle(.red)
                } else if let filename = dashboard.project.announcement.sourceFilename {
                    Text(filename).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("PDF / TXT / MD / RTF 파일을 업로드하거나 오른쪽 패널에 직접 붙여넣으세요.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            // Order matters: keep "파일 업로드" as the rightmost prominent
            // action so it sits in the same spot regardless of the secondary
            // "LLM으로 해석" button's state. The LLM button only gets enabled
            // once raw text exists, but it never *replaces* upload.
            Button {
                showingInterpretSheet = true
            } label: {
                Label("LLM으로 해석", systemImage: "sparkles")
            }
            .buttonStyle(.bordered)
            .disabled(
                interpreting ||
                dashboard.project.announcement.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
            .help("PDF 추출이 깨졌거나 텍스트만 붙여 넣었을 때, CLI가 의미를 이해해서 필드를 자동으로 채워줍니다.")

            Button {
                showingImporter = true
            } label: {
                Label("파일 업로드", systemImage: "tray.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .help("공고문 파일을 불러옵니다. 언제든 다시 눌러 새 파일로 교체할 수 있습니다.")
        }
        .padding(16)
    }

    private var rawTextPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("원본")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 12)
            TextEditor(text: $dashboard.project.announcement.rawText)
                .font(.system(.body, design: .monospaced))
                .padding(8)
        }
        .frame(minWidth: 320)
        .background(Color.secondary.opacity(0.04))
    }

    private var fieldsPane: some View {
        Form {
            Section("요약 필드") {
                TextField("대회명", text: $dashboard.project.announcement.title)
                TextField("주최/주관", text: $dashboard.project.announcement.host)
                TextField("주제", text: $dashboard.project.announcement.topic)
                TextField("참가 대상", text: $dashboard.project.announcement.participantTarget)
                TextField("제출물", text: $dashboard.project.announcement.deliverables)
                TextField("심사 기준", text: $dashboard.project.announcement.criteria, axis: .vertical)
                    .lineLimit(2...6)
                TextField("일정", text: $dashboard.project.announcement.schedule, axis: .vertical)
                    .lineLimit(2...4)
                TextField("제한 조건", text: $dashboard.project.announcement.restrictions, axis: .vertical)
                    .lineLimit(2...4)
            }
            Section("메모") {
                TextField("프로젝트 메모", text: $dashboard.project.notes, axis: .vertical)
                    .lineLimit(3...8)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 360)
    }
}
