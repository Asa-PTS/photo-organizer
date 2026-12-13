import Foundation

public struct DuplicateConfig: Sendable {
    /// Hash distance treated as the same image (with equal pixel size).
    public var exactHashDistance = 0
    /// Hash distance that is "similar" regardless of capture time (re-saves, screenshots of the same thing).
    public var anytimeHashDistance = 4
    /// Hash distance that makes a pair a candidate when taken close together in time.
    public var candidateHashDistance = 10
    /// Capture-time window for near-duplicate photos, seconds either side.
    public var photoWindow: TimeInterval = 30 * 60
    /// Feature print distance below which two items are the same scene. Calibrate on real libraries.
    public var featureDistanceThreshold = 0.35
    /// Max neighbours compared by feature print in the time window (caps cost in huge bursts of shooting).
    public var maxWindowNeighbours = 60
    /// Video exact-match tolerances.
    public var videoDurationTolerance = 0.1
    public var videoFrameHashDistance = 4
    /// Capture-time window for near-duplicate videos, seconds either side.
    public var videoWindow: TimeInterval = 10 * 60

    public init() {}
}

public enum MatchKind: Sendable, Equatable {
    case exact
    case near
}

/// Pairwise rules for "these two items are duplicates or similar".
public struct MatchRule: Sendable {
    public var config: DuplicateConfig

    public init(config: DuplicateConfig = DuplicateConfig()) { self.config = config }

    public func match(_ a: MediaItem, _ b: MediaItem) -> MatchKind? {
        guard a.id != b.id, a.kind.isStill == b.kind.isStill else { return nil }
        if let ba = a.burstID, ba == b.burstID { return .near }
        return a.kind.isStill ? matchStills(a, b) : matchVideos(a, b)
    }

    private func withinWindow(_ a: MediaItem, _ b: MediaItem, _ window: TimeInterval) -> Bool {
        guard let da = a.captureDate, let db = b.captureDate else { return false }
        return abs(da.timeIntervalSince(db)) <= window
    }

    private func featureClose(_ a: MediaItem, _ b: MediaItem) -> Bool? {
        guard let fa = a.featurePrint, let fb = b.featurePrint,
              let d = VectorMath.distance(fa, fb) else { return nil }
        return d < config.featureDistanceThreshold
    }

    private func matchStills(_ a: MediaItem, _ b: MediaItem) -> MatchKind? {
        if let ha = a.perceptualHash, let hb = b.perceptualHash {
            let d = PerceptualHash.distance(ha, hb)
            let sameSize = a.pixelWidth == b.pixelWidth && a.pixelHeight == b.pixelHeight
            if d <= config.exactHashDistance && sameSize { return .exact }
            if d <= config.anytimeHashDistance { return .near }
            if withinWindow(a, b, config.photoWindow) {
                if let close = featureClose(a, b) { return close ? .near : nil }
                return d <= config.candidateHashDistance ? .near : nil
            }
            return nil
        }
        if withinWindow(a, b, config.photoWindow), featureClose(a, b) == true { return .near }
        return nil
    }

    private func matchVideos(_ a: MediaItem, _ b: MediaItem) -> MatchKind? {
        if let da = a.duration, let db = b.duration, abs(da - db) <= config.videoDurationTolerance,
           a.pixelWidth == b.pixelWidth, a.pixelHeight == b.pixelHeight,
           let fa = a.frameHashes, let fb = b.frameHashes, fa.count == fb.count, !fa.isEmpty,
           zip(fa, fb).allSatisfy({ PerceptualHash.distance($0, $1) <= config.videoFrameHashDistance }) {
            return .exact
        }
        if withinWindow(a, b, config.videoWindow), featureClose(a, b) == true { return .near }
        return nil
    }
}

/// Finds candidate neighbours quickly (BK-tree on hashes + a capture-date sorted list),
/// then confirms each with `MatchRule`.
public struct SimilarityIndex: Sendable {
    public let rule: MatchRule
    public private(set) var items: [String: MediaItem] = [:]
    private var tree = BKTree()
    private var byDate: [(date: Date, id: String)] = []

    public init(config: DuplicateConfig = DuplicateConfig()) {
        rule = MatchRule(config: config)
    }

    public mutating func insert(_ item: MediaItem) {
        if items[item.id] != nil { remove(id: item.id) }
        items[item.id] = item
        if let h = item.perceptualHash { tree.insert(h, id: item.id) }
        if let d = item.captureDate {
            let i = insertionIndex(d)
            byDate.insert((d, item.id), at: i)
        }
    }

    @discardableResult
    public mutating func remove(id: String) -> MediaItem? {
        guard let item = items.removeValue(forKey: id) else { return nil }
        if let h = item.perceptualHash { tree.remove(h, id: id) }
        if let d = item.captureDate {
            var i = insertionIndex(d)
            while i > 0 && byDate[i - 1].date == d { i -= 1 }
            while i < byDate.count && byDate[i].date == d {
                if byDate[i].id == id { byDate.remove(at: i); break }
                i += 1
            }
        }
        return item
    }

    /// Items that match `item` (which need not be in the index), with the match kind.
    public func neighbours(of item: MediaItem) -> [(id: String, kind: MatchKind)] {
        var candidates = Set<String>()
        let c = rule.config
        if let h = item.perceptualHash {
            for hit in tree.search(h, maxDistance: c.candidateHashDistance) { candidates.insert(hit.id) }
        }
        if let d = item.captureDate {
            let window = item.kind.isStill ? c.photoWindow : c.videoWindow
            let lo = insertionIndex(d.addingTimeInterval(-window))
            var i = lo
            var taken = 0
            // Walk outward-ish: take everything in the window up to the cap, nearest in time first.
            var inWindow: [(TimeInterval, String)] = []
            while i < byDate.count && byDate[i].date <= d.addingTimeInterval(window) {
                inWindow.append((abs(byDate[i].date.timeIntervalSince(d)), byDate[i].id))
                i += 1
            }
            inWindow.sort { $0.0 < $1.0 }
            for (_, id) in inWindow where taken < c.maxWindowNeighbours {
                candidates.insert(id); taken += 1
            }
        }
        if let burst = item.burstID {
            for other in items.values where other.burstID == burst { candidates.insert(other.id) }
        }
        candidates.remove(item.id)
        return candidates.sorted().compactMap { id in
            guard let other = items[id], let kind = rule.match(item, other) else { return nil }
            return (id, kind)
        }
    }

    private func insertionIndex(_ d: Date) -> Int {
        var lo = 0, hi = byDate.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if byDate[mid].date < d { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
