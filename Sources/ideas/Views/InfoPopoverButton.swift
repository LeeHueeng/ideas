import SwiftUI

/// Small "i" affordance that opens a SwiftUI popover with a longer explanation.
/// Used in places where the inline UI label is too short to convey what an
/// option actually does (e.g. wiki task kinds, raw-source slots) — the user
/// can click it to peek at a multi-paragraph description without leaving the
/// screen.
struct InfoPopoverButton: View {
    let title: String
    let icon: String
    let message: String
    var helpText: String = "설명 보기"
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help(helpText)
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .foregroundStyle(.tint)
                        .font(.title3)
                    Text(title)
                        .font(.headline)
                }
                Divider()
                Text(message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Spacer()
                    Button("닫기") { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(16)
            .frame(width: 360)
        }
    }
}
