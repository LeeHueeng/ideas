import Foundation
import CryptoKit

struct MindmapNode: Identifiable, Hashable {
    enum Kind: String, Codable, Hashable {
        case root
        case category
        case keyword
        case idea
    }
    let id: UUID
    var title: String
    var kind: Kind
    var weight: Double
    var parentID: UUID?
}

struct MindmapEdge: Identifiable, Hashable {
    let id: UUID
    var fromID: UUID
    var toID: UUID
}

struct Mindmap: Hashable {
    var nodes: [MindmapNode]
    var edges: [MindmapEdge]
}

struct MindmapBuilder {
    static func build(project: Project) -> Mindmap {
        let projKey = project.id.uuidString
        let rootTitle = project.announcement.title.isEmpty ? project.name : project.announcement.title
        let rootID = stableUUID("\(projKey)|root")
        let root = MindmapNode(id: rootID, title: rootTitle, kind: .root, weight: 1.0, parentID: nil)

        let aggregates = SimpleKeywordExtractor.aggregateKeywords(from: project.ideas, limit: 14)
        let maxCount = max(1, aggregates.map { $0.1 }.max() ?? 1)

        let kwCatID = stableUUID("\(projKey)|cat|keyword")
        let ideaCatID = stableUUID("\(projKey)|cat|idea")
        let critCatID = stableUUID("\(projKey)|cat|criteria")
        let keywordsCategory = MindmapNode(id: kwCatID, title: "키워드", kind: .category, weight: 0.85, parentID: root.id)
        let ideasCategory = MindmapNode(id: ideaCatID, title: "아이디어", kind: .category, weight: 0.85, parentID: root.id)
        let criteriaCategory = MindmapNode(id: critCatID, title: "심사 기준", kind: .category, weight: 0.85, parentID: root.id)

        var nodes: [MindmapNode] = [root, keywordsCategory, ideasCategory, criteriaCategory]
        var edges: [MindmapEdge] = [
            MindmapEdge(id: stableUUID("\(projKey)|edge|root|kwcat"), fromID: root.id, toID: keywordsCategory.id),
            MindmapEdge(id: stableUUID("\(projKey)|edge|root|ideacat"), fromID: root.id, toID: ideasCategory.id),
            MindmapEdge(id: stableUUID("\(projKey)|edge|root|critcat"), fromID: root.id, toID: criteriaCategory.id)
        ]

        for (kw, count) in aggregates {
            let nID = stableUUID("\(projKey)|kw|\(kw)")
            let n = MindmapNode(
                id: nID,
                title: kw,
                kind: .keyword,
                weight: 0.3 + 0.7 * (Double(count) / Double(maxCount)),
                parentID: keywordsCategory.id
            )
            nodes.append(n)
            edges.append(MindmapEdge(id: stableUUID("\(projKey)|edge|kwcat|\(kw)"), fromID: keywordsCategory.id, toID: n.id))
        }

        for idea in project.ideas.prefix(20) {
            let weight = 0.4 + Double(idea.score.total) / 20.0
            let n = MindmapNode(
                id: stableUUID("\(projKey)|idea|\(idea.id.uuidString)"),
                title: idea.title,
                kind: .idea,
                weight: min(1.0, weight),
                parentID: ideasCategory.id
            )
            nodes.append(n)
            edges.append(MindmapEdge(id: stableUUID("\(projKey)|edge|ideacat|\(idea.id.uuidString)"), fromID: ideasCategory.id, toID: n.id))
        }

        let criteriaItems = splitCriteria(project.announcement.criteria)
        for c in criteriaItems.prefix(8) {
            let nID = stableUUID("\(projKey)|crit|\(c)")
            let n = MindmapNode(id: nID, title: c, kind: .category, weight: 0.6, parentID: criteriaCategory.id)
            nodes.append(n)
            edges.append(MindmapEdge(id: stableUUID("\(projKey)|edge|critcat|\(c)"), fromID: criteriaCategory.id, toID: n.id))
        }

        return Mindmap(nodes: nodes, edges: edges)
    }

    /// Deterministic UUID v3-style from an MD5 hash of `seed`. Two calls with
    /// the same string yield the same UUID — required so the mindmap's layout
    /// dictionary keys match the ForEach iteration keys across re-renders.
    private static func stableUUID(_ seed: String) -> UUID {
        let digest = Insecure.MD5.hash(data: Data(seed.utf8))
        var b = Array(digest)
        b[6] = (b[6] & 0x0F) | 0x30
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
    }

    private static func splitCriteria(_ text: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",·•/、，\n")
        return text.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.count <= 32 }
    }
}
