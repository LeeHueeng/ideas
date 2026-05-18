import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @State private var preview: String = ""
    @State private var format: ExportFormat = .markdown
    @State private var showSaveSheet = false
    @State private var building: Bool = false
    @State private var rebuildTask: Task<Void, Never>?

    enum ExportFormat: String, CaseIterable, Identifiable {
        case markdown, csv
        var id: String { rawValue }
        var label: String { rawValue.uppercased() }
        var contentType: UTType {
            switch self {
            case .markdown: return UTType(filenameExtension: "md") ?? .plainText
            case .csv: return .commaSeparatedText
            }
        }
        var defaultName: String {
            switch self {
            case .markdown: return "project.md"
            case .csv: return "ideas.csv"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            // ScrollableTextView wraps NSTextView, which virtualizes glyph
            // layout per visible line. The old SwiftUI `Text(preview)` with
            // `.textSelection(.enabled)` laid out the entire monospaced string
            // at once and was the main reason export felt slow.
            ScrollableTextView(text: preview.isEmpty ? "미리보기가 비어 있습니다." : preview)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.secondary.opacity(0.03))
        }
        .onAppear { scheduleRebuild(immediate: true) }
        .onChange(of: format) { _, _ in scheduleRebuild(immediate: true) }
        // Watch the cheap timestamp instead of the whole Project tree —
        // .onChange on Equatable Project performed a deep equality check
        // (including every Run's stdout) on every keystroke elsewhere.
        .onChange(of: dashboard.project.updatedAt) { _, _ in scheduleRebuild(immediate: false) }
        .fileExporter(
            isPresented: $showSaveSheet,
            document: TextDocument(text: preview, contentType: format.contentType),
            contentType: format.contentType,
            defaultFilename: format.defaultName
        ) { _ in }
    }

    private var header: some View {
        HStack {
            Text("내보내기").font(.title2.weight(.semibold))
            if building {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Picker("형식", selection: $format) {
                ForEach(ExportFormat.allCases) { f in
                    Text(f.label).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
            Button {
                scheduleRebuild(immediate: true)
                showSaveSheet = true
            } label: {
                Label("저장", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
    }

    private func scheduleRebuild(immediate: Bool) {
        rebuildTask?.cancel()
        let snapshot = dashboard.project
        let fmt = format
        rebuildTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled { return }
            }
            await MainActor.run { building = true }
            // Build off the main thread — the CSV/markdown loop walks every
            // idea and concatenates ~kilobytes of text.
            let built: String = await Task.detached(priority: .userInitiated) {
                switch fmt {
                case .markdown: return ExportService.projectMarkdown(snapshot)
                case .csv:      return ExportService.ideasCSV(snapshot)
                }
            }.value
            if Task.isCancelled { return }
            await MainActor.run {
                preview = built
                building = false
            }
        }
    }
}

struct TextDocument: FileDocument {
    static var readableContentTypes: [UTType] = [.plainText, .commaSeparatedText]
    static var writableContentTypes: [UTType] = [.plainText, .commaSeparatedText]
    var text: String
    var contentType: UTType
    init(text: String, contentType: UTType) {
        self.text = text
        self.contentType = contentType
    }
    init(configuration: ReadConfiguration) throws {
        self.text = ""
        self.contentType = .plainText
        if let data = configuration.file.regularFileContents {
            self.text = String(data: data, encoding: .utf8) ?? ""
        }
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = text.data(using: .utf8) ?? Data()
        return FileWrapper(regularFileWithContents: data)
    }
}
