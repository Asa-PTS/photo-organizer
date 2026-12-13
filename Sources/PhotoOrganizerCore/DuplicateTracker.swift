import Foundation

public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: Int
    public var memberIDs: Set<String>
    /// True when every link in the group is an exact duplicate (same picture, re-saved or copied).
    public var isExactOnly: Bool
}

/// Maintains duplicate groups as items are inserted, changed or removed.
/// Used for both the initial scan (insert everything) and incremental updates.
public struct DuplicateTracker: Sendable {
    public private(set) var index: SimilarityIndex
    public private(set) var groups: [Int: DuplicateGroup] = [:]
    private var groupOf: [String: Int] = [:]
    private var nextGroupID = 1

    public init(config: DuplicateConfig = DuplicateConfig()) {
        index = SimilarityIndex(config: config)
    }

    public func group(containing id: String) -> DuplicateGroup? {
        groupOf[id].flatMap { groups[$0] }
    }

    /// Inserts (or re-inserts a changed) item. Returns the ids of groups created or changed.
    @discardableResult
    public mutating func insert(_ item: MediaItem) -> Set<Int> {
        var touched = Set<Int>()
        if index.items[item.id] != nil { touched.formUnion(remove(id: item.id)) }
        let matches = index.neighbours(of: item)
        index.insert(item)
        guard !matches.isEmpty else { return touched }

        let allExact = matches.allSatisfy { $0.kind == .exact }
        var members: Set<String> = [item.id]
        var exactOnly = allExact
        var absorbed: [Int] = []
        for m in matches {
            if let g = groupOf[m.id], let existing = groups[g] {
                if !absorbed.contains(g) {
                    absorbed.append(g)
                    members.formUnion(existing.memberIDs)
                    exactOnly = exactOnly && existing.isExactOnly
                }
            } else {
                members.insert(m.id)
            }
        }
        // Keep the oldest group id so the UI's "already reviewed" state stays attached.
        let gid = absorbed.min() ?? allocateID()
        for g in absorbed where g != gid { groups.removeValue(forKey: g); touched.insert(g) }
        groups[gid] = DuplicateGroup(id: gid, memberIDs: members, isExactOnly: exactOnly)
        for m in members { groupOf[m] = gid }
        touched.insert(gid)
        return touched
    }

    /// Removes an item (deleted from the library). Its old group is re-split if needed.
    @discardableResult
    public mutating func remove(id: String) -> Set<Int> {
        index.remove(id: id)
        guard let gid = groupOf.removeValue(forKey: id), let old = groups.removeValue(forKey: gid) else { return [] }
        var touched: Set<Int> = [gid]
        let remaining = old.memberIDs.subtracting([id])
        for m in remaining { groupOf[m] = nil }

        // Re-group the remaining members among themselves.
        var uf = UnionFind(remaining)
        var nonExactMembers = Set<String>()
        var linked = Set<String>()
        for m in remaining.sorted() {
            guard let item = index.items[m] else { continue }
            for n in index.neighbours(of: item) where remaining.contains(n.id) {
                uf.union(m, n.id)
                linked.insert(m); linked.insert(n.id)
                if n.kind != .exact { nonExactMembers.insert(m) }
            }
        }
        var components: [String: Set<String>] = [:]
        for m in linked { components[uf.find(m), default: []].insert(m) }
        var reusedOld = false
        for (_, comp) in components.sorted(by: { $0.value.min()! < $1.value.min()! }) where comp.count >= 2 {
            let newID: Int
            if !reusedOld { newID = gid; reusedOld = true } else { newID = allocateID() }
            let exact = old.isExactOnly || comp.allSatisfy { !nonExactMembers.contains($0) }
            groups[newID] = DuplicateGroup(id: newID, memberIDs: comp, isExactOnly: exact)
            for m in comp { groupOf[m] = newID }
            touched.insert(newID)
        }
        return touched
    }

    private mutating func allocateID() -> Int {
        defer { nextGroupID += 1 }
        return nextGroupID
    }
}

struct UnionFind {
    private var parent: [String: String] = [:]

    init<S: Sequence>(_ ids: S) where S.Element == String {
        for id in ids { parent[id] = id }
    }

    mutating func find(_ x: String) -> String {
        var root = x
        while let p = parent[root], p != root { root = p }
        var cur = x
        while let p = parent[cur], p != root { parent[cur] = root; cur = p }
        return root
    }

    mutating func union(_ a: String, _ b: String) {
        let ra = find(a), rb = find(b)
        if ra != rb { if ra < rb { parent[rb] = ra } else { parent[ra] = rb } }
    }
}
