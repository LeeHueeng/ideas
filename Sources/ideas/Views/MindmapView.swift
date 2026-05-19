import SwiftUI
import AppKit

struct MindmapView: View {
    @ObservedObject var dashboard: ProjectDashboardModel
    @State private var selectedNode: MindmapNode?
    @State private var nodeOffsets: [UUID: CGSize] = [:]
    @State private var dragStart: [UUID: CGSize] = [:]
    @State private var viewportOffset: CGSize = .zero
    @State private var viewportDragStart: CGSize = .zero
    @State private var zoom: CGFloat = 1.0
    @State private var zoomStart: CGFloat = 1.0

    /// Cached mindmap. Rebuilding involves MD5 hashing per node — recomputing
    /// it inside `body` made every unrelated state change repaint the canvas
    /// from scratch.
    @State private var cachedMindmap: Mindmap = Mindmap(nodes: [], edges: [])
    @State private var cacheKey: String = ""

    private func currentCacheKey() -> String {
        let p = dashboard.project
        return "\(p.id)|\(p.ideas.count)|\(p.announcement.title)|\(p.announcement.criteria.hashValue)|\(p.name)"
    }

    private var mindmap: Mindmap { cachedMindmap }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if dashboard.project.ideas.isEmpty {
                emptyState
            } else {
                HSplitView {
                    canvas
                    detail
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { rebuildIfNeeded() }
        .onChange(of: currentCacheKey()) { _, _ in rebuildIfNeeded() }
    }

    private func rebuildIfNeeded() {
        let key = currentCacheKey()
        if key != cacheKey {
            cachedMindmap = MindmapBuilder.build(project: dashboard.project)
            cacheKey = key
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("마인드맵은 아이디어가 있을 때만 그려져요")
                .font(.title3.weight(.semibold))
            Text("실행 탭에서 ▶ 실행을 한 번 누르면\n중앙에 공고문 주제, 주변에 키워드·아이디어·심사 기준이 노드로 펼쳐집니다.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)
            Button {
                dashboard.tab = .run
            } label: {
                Label("실행 탭으로", systemImage: "play.rectangle")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private var header: some View {
        HStack {
            Text("마인드맵")
                .font(.title2.weight(.semibold))
            Spacer()
            Text("키워드 \(mindmap.nodes.filter { $0.kind == .keyword }.count) · 아이디어 \(mindmap.nodes.filter { $0.kind == .idea }.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let mm = mindmap
            let layout = layoutPositions(mindmap: mm, size: proxy.size)
            ZStack {
                // Background that fills GeometryReader. Drags on this empty
                // area pan the whole viewport (node drags still work because
                // node gestures take precedence over the background gesture).
                Color.secondary.opacity(0.04)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                // Hold ⌥ Option (or ⌘ Command) and drag
                                // vertically to zoom — drag up zooms in,
                                // down zooms out. Otherwise the drag pans.
                                let mods = NSEvent.modifierFlags
                                if mods.contains(.option) || mods.contains(.command) {
                                    let factor = 1.0 - Double(value.translation.height) / 250.0
                                    zoom = max(0.3, min(3.0, zoomStart * factor))
                                } else {
                                    viewportOffset = CGSize(
                                        width: viewportDragStart.width + value.translation.width,
                                        height: viewportDragStart.height + value.translation.height
                                    )
                                }
                            }
                            .onEnded { _ in
                                viewportDragStart = viewportOffset
                                zoomStart = zoom
                            }
                    )

                ZStack {
                    ForEach(mm.edges) { edge in
                        if let from = layout[edge.fromID], let to = layout[edge.toID] {
                            let fromOff = nodeOffsets[edge.fromID] ?? .zero
                            let toOff = nodeOffsets[edge.toID] ?? .zero
                            Path { p in
                                p.move(to: CGPoint(x: from.x + fromOff.width, y: from.y + fromOff.height))
                                p.addLine(to: CGPoint(x: to.x + toOff.width, y: to.y + toOff.height))
                            }
                            .stroke(Color.secondary.opacity(0.4), lineWidth: 1)
                        }
                    }
                    ForEach(mm.nodes) { node in
                        if let pos = layout[node.id] {
                            let off = nodeOffsets[node.id] ?? .zero
                            NodeBubble(node: node, isSelected: selectedNode?.id == node.id)
                                .position(x: pos.x + off.width, y: pos.y + off.height)
                                .onTapGesture { selectedNode = node }
                                .gesture(
                                    DragGesture()
                                        .onChanged { value in
                                            let base = dragStart[node.id] ?? (nodeOffsets[node.id] ?? .zero)
                                            if dragStart[node.id] == nil { dragStart[node.id] = base }
                                            // Divide by zoom so the node tracks
                                            // the cursor 1:1 in screen space.
                                            nodeOffsets[node.id] = CGSize(
                                                width: base.width + value.translation.width / zoom,
                                                height: base.height + value.translation.height / zoom
                                            )
                                        }
                                        .onEnded { _ in
                                            dragStart[node.id] = nil
                                        }
                                )
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .scaleEffect(zoom, anchor: .center)
                .offset(viewportOffset)
                .allowsHitTesting(true)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        zoom = max(0.3, min(3.0, zoomStart * value))
                    }
                    .onEnded { _ in
                        zoomStart = zoom
                    }
            )
            // Captures scrollWheel + pinch events from the mouse/trackpad. Its
            // hitTest returns nil so clicks/drags still reach the canvas.
            .overlay(
                MindmapScrollHandler(zoom: $zoom, offset: $viewportOffset)
            )
            .overlay(alignment: .topLeading) {
                legend
                    .padding(12)
            }
            .overlay(alignment: .bottomTrailing) {
                zoomControls
                    .padding(12)
            }
        }
        .frame(minWidth: 480, minHeight: 360, maxHeight: .infinity)
    }

    /// Color key for the canvas. Matches `NodeBubble.background` so the user
    /// can read the dot colors and know what each cluster means.
    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            legendRow(color: .accentColor, label: "주제 (공고문)")
            legendRow(color: .accentColor.opacity(0.35), label: "카테고리 · 심사 기준")
            legendRow(color: .green.opacity(0.55), label: "키워드 (진할수록 자주 등장)")
            legendRow(color: .pink.opacity(0.55), label: "아이디어 (진할수록 점수 높음)")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18), lineWidth: 0.5))
    }

    private func legendRow(color: Color, label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(label).font(.caption2)
        }
    }

    private var zoomControls: some View {
        HStack(spacing: 4) {
            Button {
                let next = max(0.3, zoom - 0.15)
                zoom = next; zoomStart = next
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .help("축소")
            Text("\(Int(zoom * 100))%")
                .font(.caption.monospacedDigit())
                .frame(width: 42)
            Button {
                let next = min(3.0, zoom + 0.15)
                zoom = next; zoomStart = next
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .help("확대")
            Divider().frame(height: 16)
            Button {
                zoom = 1.0; zoomStart = 1.0
                viewportOffset = .zero; viewportDragStart = .zero
            } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .help("뷰 초기화 (줌·위치·노드)")
            Button {
                nodeOffsets.removeAll(); dragStart.removeAll()
            } label: {
                Image(systemName: "wand.and.rays")
            }
            .help("노드 위치만 초기화")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.thinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.secondary.opacity(0.2), lineWidth: 0.5))
        .help("⌥/⌘ + 스크롤 = 줌 · 스크롤 = 이동 · 핀치 = 줌 · 드래그 = 이동")
    }

    private var detail: some View {
        Group {
            if let node = selectedNode {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(node.title).font(.title3.weight(.semibold))
                        Text("종류: \(node.kind.rawValue)").font(.caption).foregroundStyle(.secondary)

                        if node.kind == .keyword {
                            let related = dashboard.project.ideas.filter {
                                $0.keywords.contains(where: { $0.localizedCaseInsensitiveContains(node.title) })
                            }
                            sectionHeader("관련 아이디어 (\(related.count))")
                            ForEach(related) { idea in
                                IdeaMini(idea: idea) {
                                    dashboard.jumpToIdea(idea.id)
                                }
                            }
                        } else if node.kind == .idea {
                            if let idea = dashboard.project.ideas.first(where: { $0.title == node.title }) {
                                IdeaMini(idea: idea) {
                                    dashboard.jumpToIdea(idea.id)
                                }
                            }
                        } else if node.kind == .root || node.kind == .category {
                            Text(dashboard.project.announcement.summaryBlock)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                }
            } else {
                ContentUnavailableView("노드를 선택하세요", systemImage: "point.3.connected.trianglepath.dotted")
            }
        }
        // Pinned width: prevents HSplitView from re-balancing whenever a
        // node is selected and the detail panel's intrinsic content size
        // changes. Canvas stays wide and steady.
        .frame(minWidth: 260, idealWidth: 300, maxWidth: 340, maxHeight: .infinity)
    }

    @ViewBuilder
    private func sectionHeader(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(.secondary)
    }

    private func layoutPositions(mindmap: Mindmap, size: CGSize) -> [UUID: CGPoint] {
        var positions: [UUID: CGPoint] = [:]
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        guard let root = mindmap.nodes.first(where: { $0.kind == .root }) else { return positions }
        positions[root.id] = center

        let categories = mindmap.nodes.filter { $0.parentID == root.id }
        for (i, cat) in categories.enumerated() {
            let angle: CGFloat = (CGFloat(i) / CGFloat(max(categories.count, 1))) * 2.0 * .pi
            let r: CGFloat = min(size.width, size.height) / 3.5
            let p = CGPoint(x: center.x + r * Foundation.cos(angle), y: center.y + r * Foundation.sin(angle))
            positions[cat.id] = p

            let children = mindmap.nodes.filter { $0.parentID == cat.id }
            for (j, child) in children.enumerated() {
                let spread = CGFloat(children.count)
                let inner: CGFloat = (CGFloat(j) - (spread - 1) / 2.0) * 0.32
                let childAngle: CGFloat = angle + inner
                let cr: CGFloat = r * 1.65
                let cp = CGPoint(x: center.x + cr * Foundation.cos(childAngle), y: center.y + cr * Foundation.sin(childAngle))
                positions[child.id] = cp
            }
        }
        return positions
    }
}

private struct NodeBubble: View {
    let node: MindmapNode
    let isSelected: Bool

    var body: some View {
        Text(node.title)
            .font(font)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: 180)
            .background(
                Capsule().fill(background)
            )
            .overlay(
                Capsule().stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .foregroundStyle(foreground)
    }

    private var background: Color {
        switch node.kind {
        case .root: return Color.accentColor
        case .category: return Color.accentColor.opacity(0.2)
        case .keyword: return Color.green.opacity(0.18 + 0.4 * node.weight)
        case .idea: return Color.pink.opacity(0.18 + 0.4 * node.weight)
        }
    }
    private var foreground: Color {
        switch node.kind {
        case .root: return .white
        case .category: return .primary
        case .keyword, .idea: return .primary
        }
    }
    private var font: Font {
        switch node.kind {
        case .root: return .headline
        case .category: return .subheadline.weight(.medium)
        default: return .caption
        }
    }
}

private struct IdeaMini: View {
    let idea: Idea
    var onOpen: (() -> Void)? = nil

    var body: some View {
        Button(action: { onOpen?() }) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(idea.title).font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !idea.oneLiner.isEmpty {
                        Text(idea.oneLiner).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Image(systemName: "arrow.up.right.square")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("아이디어 탭으로 이동")
    }
}
