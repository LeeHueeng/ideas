import SwiftUI

/// Modal that picks the project kind on creation. Two big tappable cards so
/// the user clearly sees the two paths before committing.
struct NewProjectSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var hoverKind: ProjectKind?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("새 프로젝트")
                    .font(.title3.weight(.semibold))
                Text("어떤 용도로 시작할지 골라주세요. 나중에 바꿀 수는 없으니 한 번에 정하면 좋아요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 12) {
                kindCard(
                    kind: .competition,
                    icon: "trophy.fill",
                    title: "대회 / 공모전",
                    blurb: "공고문 PDF·이미지 업로드 → AI CLI 병렬로 아이디어 생성, 마인드맵·위키·기획서로 정리.",
                    bullets: [
                        "공고문 자동 필드 추출",
                        "역할 × CLI 병렬 실행",
                        "마인드맵 · 위키 · 기획서"
                    ]
                )
                kindCard(
                    kind: .ideaHelper,
                    icon: "sparkles",
                    title: "아이디어 도우미",
                    blurb: "거친 메모 한 덩이로 시작 — 동일 파이프라인이지만 1인 창업/사이드 프로젝트 톤.",
                    bullets: [
                        "공고문·심사 기준 필요 없음",
                        "메모에서 변형 N개 생성",
                        "여러 번 다시 다듬기"
                    ]
                )
                kindCard(
                    kind: .validation,
                    icon: "checkmark.shield.fill",
                    title: "기획서 검증",
                    blurb: "이미 작성한 기획서 MD를 넣으면 보완 아이디어·확장 포인트·평가 점수를 받아볼 수 있어요.",
                    bullets: [
                        "[보완]·[확장]·[검증] 분류 제안",
                        "심사위원 N명 동시 채점",
                        "원본 + 아이디어 결합 새 버전"
                    ]
                )
            }

            HStack {
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 900)
    }

    private func kindCard(
        kind: ProjectKind,
        icon: String,
        title: String,
        blurb: String,
        bullets: [String]
    ) -> some View {
        let isHovered = hoverKind == kind
        return Button {
            appState.createNewProject(kind: kind)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Text(title).font(.headline)
                    Spacer()
                    Image(systemName: "arrow.right.circle.fill")
                        .foregroundStyle(.tertiary)
                        .opacity(isHovered ? 1.0 : 0.4)
                }
                Text(blurb)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(bullets, id: \.self) { b in
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark")
                                .font(.caption2)
                                .foregroundStyle(.tint)
                            Text(b).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isHovered ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isHovered ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.18), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoverKind = hovering ? kind : nil
        }
    }
}
