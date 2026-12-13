/// BK-tree over 64-bit hashes with Hamming distance. Supports tombstone removal.
public struct BKTree: Sendable {
    private struct Node: Sendable {
        var hash: UInt64
        var ids: [String]
        var children: [Int: Int] // distance -> node index
    }

    private var nodes: [Node] = []
    public private(set) var count = 0

    public init() {}

    public mutating func insert(_ hash: UInt64, id: String) {
        count += 1
        guard !nodes.isEmpty else {
            nodes.append(Node(hash: hash, ids: [id], children: [:]))
            return
        }
        var i = 0
        while true {
            let d = PerceptualHash.distance(nodes[i].hash, hash)
            if d == 0 { nodes[i].ids.append(id); return }
            if let next = nodes[i].children[d] {
                i = next
            } else {
                nodes.append(Node(hash: hash, ids: [id], children: [:]))
                nodes[i].children[d] = nodes.count - 1
                return
            }
        }
    }

    /// Removes one id stored under `hash`. Returns true if it was present.
    @discardableResult
    public mutating func remove(_ hash: UInt64, id: String) -> Bool {
        guard !nodes.isEmpty else { return false }
        var i = 0
        while true {
            let d = PerceptualHash.distance(nodes[i].hash, hash)
            if d == 0 {
                guard let k = nodes[i].ids.firstIndex(of: id) else { return false }
                nodes[i].ids.remove(at: k) // node stays as a routing point
                count -= 1
                return true
            }
            guard let next = nodes[i].children[d] else { return false }
            i = next
        }
    }

    /// All (id, distance) with Hamming distance <= `maxDistance`.
    public func search(_ hash: UInt64, maxDistance: Int) -> [(id: String, distance: Int)] {
        guard !nodes.isEmpty else { return [] }
        var out: [(String, Int)] = []
        var stack = [0]
        while let i = stack.popLast() {
            let node = nodes[i]
            let d = PerceptualHash.distance(node.hash, hash)
            if d <= maxDistance { for id in node.ids { out.append((id, d)) } }
            for (cd, child) in node.children where cd >= d - maxDistance && cd <= d + maxDistance {
                stack.append(child)
            }
        }
        return out.map { (id: $0.0, distance: $0.1) }
    }
}
