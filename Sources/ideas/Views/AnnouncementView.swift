import SwiftUI
import UniformTypeIdentifiers

struct AnnouncementView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @EnvironmentObject var appState: AppState
    @State private var showingImporter = false
    @State private var showingInterpretSheet = false
    @State private var interpreting = false

    private var isHelper: Bool { dashboard.project.kind == .ideaHelper }
    private var isValidation: Bool { dashboard.project.kind == .validation }
    /// Both helper and validation skip the structured competition fields and
    /// show only the source-text editor.
    private var isSimplifiedKind: Bool { isHelper || isValidation }

    private var sourceTitle: String {
        switch dashboard.project.kind {
        case .competition: return "공고문"
        case .ideaHelper:  return "메모"
        case .validation:  return "기획서"
        }
    }

    private var sourceBodyTitle: String {
        switch dashboard.project.kind {
        case .competition: return "원본"
        case .ideaHelper:  return "메모 본문"
        case .validation:  return "기획서 본문"
        }
    }

    private var emptyHint: String {
        switch dashboard.project.kind {
        case .competition:
            return "PDF / TXT / MD / RTF · 이미지(PNG·JPEG·HEIC OCR) 업로드 또는 직접 붙여넣기."
        case .ideaHelper:
            return "머릿속의 아이디어·고민·맥락을 자유롭게 적어두세요. 실행 탭에서 CLI가 이걸 읽고 여러 변형을 만들어줍니다."
        case .validation:
            return "검증할 기획서 본문을 붙여넣거나 MD/PDF 파일을 가져오세요. 실행 탭에서 보완 아이디어를 받고, 최종 기획에서 평가를 받을 수 있어요."
        }
    }

    private var uploadButtonTitle: String {
        switch dashboard.project.kind {
        case .competition: return "파일 업로드"
        case .ideaHelper:  return "메모 파일 가져오기"
        case .validation:  return "기획서 파일 가져오기"
        }
    }

    private var uploadHelpText: String {
        switch dashboard.project.kind {
        case .competition:
            return "공고문 파일을 불러옵니다. 언제든 다시 눌러 새 파일로 교체할 수 있습니다."
        case .ideaHelper:
            return "텍스트 / 마크다운 / PDF / 이미지에서 메모를 가져옵니다. 직접 입력도 됩니다."
        case .validation:
            return "기획서 MD/TXT/PDF를 가져옵니다. 가져오면 자동으로 '최종 기획' 탭에도 추가되어 바로 평가를 받을 수 있어요."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            // Helper / validation modes skip the structured fields pane —
            // the source text is the whole input. Competition keeps the
            // split view so users can verify the auto-extracted fields.
            if isSimplifiedKind {
                rawTextPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    rawTextPane
                    fieldsPane
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            // Images go through Vision OCR in `DocumentParser.readImage`.
            // PNG / JPEG cover screenshots; HEIC covers the default macOS
            // screenshot format on Apple Silicon; `.image` is the umbrella
            // type that lets the panel also accept WebP / TIFF / GIF.
            allowedContentTypes: [
                .pdf, .plainText, .text, .rtf,
                UTType(filenameExtension: "md") ?? .plainText,
                .image, .png, .jpeg, .heic, .tiff
            ],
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
                Text(sourceTitle)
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
                    Text(emptyHint)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            // Competition-only: structured-field interpretation. Helper /
            // validation don't have host/criteria/등 so the button is hidden.
            if !isSimplifiedKind {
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
            }

            Button {
                showingImporter = true
            } label: {
                Label(uploadButtonTitle, systemImage: "tray.and.arrow.down")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .help(uploadHelpText)
        }
        .padding(16)
    }

    private var rawTextPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(sourceBodyTitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 12)
            TextEditor(text: $dashboard.project.announcement.rawText)
                .font(.system(.body, design: .monospaced))
                .padding(8)
            // Helper / validation modes tuck the tech-stack section right
            // under the source text — it's the only structured slot those
            // simplified kinds have.
            if isSimplifiedKind {
                Divider()
                TechStackSection(stack: $dashboard.project.techStack)
                    .padding(12)
            }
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
            Section("기술 스택 (선택)") {
                TechStackSection(stack: $dashboard.project.techStack, compact: true)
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

/// Reusable form-style block for tech-stack preferences. Embedded in the
/// fields pane for competition projects and directly under the memo for
/// helper projects. Empty fields = "no preference"; the prompt builder
/// skips them so the LLM only sees what the user actually committed to.
private struct TechStackSection: View {
    @Binding var stack: TechStack
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            if !compact {
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver")
                        .foregroundStyle(.tint)
                    Text("기술 스택 (선택)").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("비워두면 AI가 추천")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Picker("형태", selection: $stack.formFactor) {
                ForEach(TechStack.FormFactor.allCases) { ff in
                    Label(ff.displayName, systemImage: ff.iconName).tag(ff)
                }
            }
            .pickerStyle(.menu)
            .help("최종 결과물의 형태. 정하면 AI가 그 플랫폼에 맞는 아이디어/구조를 우선 제안.")

            row(label: "프런트엔드", placeholder: "예: React, Next.js, SwiftUI",
                value: $stack.frontend)
            row(label: "백엔드", placeholder: "예: Node.js, FastAPI, Spring",
                value: $stack.backend)
            row(label: "DB", placeholder: "예: PostgreSQL, SQLite, Firestore",
                value: $stack.database)
            row(label: "AI / 모델", placeholder: "예: Claude API, 로컬 LLM, OpenAI",
                value: $stack.ai)
            row(label: "인프라", placeholder: "예: Vercel, AWS, 라즈베리파이",
                value: $stack.infra)
            row(label: "기타", placeholder: "예: 라이브러리·서드파티 SaaS·하드웨어",
                value: $stack.other)
        }
    }

    private func row(label: String, placeholder: String, value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)
            TextField(placeholder, text: value)
                .textFieldStyle(.roundedBorder)
                .font(.callout)
        }
    }
}
