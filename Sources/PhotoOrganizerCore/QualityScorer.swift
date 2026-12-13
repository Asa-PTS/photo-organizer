import Foundation

public struct ScoringWeights: Sendable {
    public var aesthetics = 0.30
    public var sharpness = 0.20
    public var faces = 0.20
    public var exposure = 0.10
    public var resolution = 0.10
    public var userSignals = 0.10
    /// Multiplier applied to the aesthetics part when Vision calls the image a "utility" shot.
    public var utilityPenalty = 0.5
    public init() {}
}

/// Scores items 0...1 relative to the other items in their group.
public struct QualityScorer: Sendable {
    public var weights: ScoringWeights

    public init(weights: ScoringWeights = ScoringWeights()) { self.weights = weights }

    /// Missing signals are left out and the remaining weights are renormalised,
    /// so an item is never punished for a signal the analyzer could not compute.
    public func score(_ item: MediaItem, maxPixelsInGroup: Int) -> Double {
        let w = weights
        var parts: [(weight: Double, value: Double)] = []
        if let a = item.quality.aesthetics {
            parts.append((w.aesthetics, clamp(a) * (item.quality.isUtility ? w.utilityPenalty : 1)))
        }
        if let s = item.quality.sharpness { parts.append((w.sharpness, clamp(s))) }
        if let f = item.quality.faceQuality { parts.append((w.faces, clamp(f))) }
        if let c = item.quality.clippedFraction { parts.append((w.exposure, 1 - clamp(c))) }
        if maxPixelsInGroup > 0 {
            parts.append((w.resolution, Double(item.pixelCount) / Double(maxPixelsInGroup)))
        }
        let user = (item.isFavorite ? 0.5 : 0) + (item.isEdited ? 0.25 : 0) + (item.isBurstPick ? 0.25 : 0)
        parts.append((w.userSignals, min(1, user)))
        let total = parts.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return 0 }
        return parts.reduce(0) { $0 + $1.weight * $1.value } / total
    }

    /// Items sorted best first. Ties: more pixels, then newer, then id.
    public func ranked(_ items: [MediaItem]) -> [(item: MediaItem, score: Double)] {
        let maxPixels = items.map(\.pixelCount).max() ?? 0
        return items.map { ($0, score($0, maxPixelsInGroup: maxPixels)) }
            .sorted { a, b in
                if abs(a.1 - b.1) > 1e-9 { return a.1 > b.1 }
                if a.0.pixelCount != b.0.pixelCount { return a.0.pixelCount > b.0.pixelCount }
                let da = a.0.captureDate ?? .distantPast, db = b.0.captureDate ?? .distantPast
                if da != db { return da > db }
                return a.0.id < b.0.id
            }
            .map { (item: $0.0, score: $0.1) }
    }

    private func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
}

public enum FlagReason: String, Codable, Sendable {
    /// More than `largeGroupThreshold` similar items.
    case largeGroup
    /// The best items scored too close together for the app to be confident.
    case closeCall
}

public struct GroupDecision: Hashable, Sendable {
    public let groupID: Int
    /// Best first.
    public let keep: [String]
    /// Pre-selected for deletion on the review screen. Never deleted without confirmation.
    public let proposeDelete: [String]
    public let flags: Set<FlagReason>
    public let scores: [String: Double]

    public var needsReview: Bool { !flags.isEmpty }
}

public struct DecisionPolicy: Sendable {
    /// Groups with more members than this keep `keepInLargeGroup` and are flagged.
    public var largeGroupThreshold = 5
    public var keepInLargeGroup = 3
    public var keepInSmallGroup = 1
    /// Exact-duplicate groups keep 1 copy whatever their size (3 identical copies would be pointless).
    public var keepInExactGroup = 1
    /// Flag when the last kept and first proposed item are within this score margin.
    public var closeCallMargin = 0.05

    public init() {}
}

public struct GroupDecider: Sendable {
    public var scorer: QualityScorer
    public var policy: DecisionPolicy

    public init(scorer: QualityScorer = QualityScorer(), policy: DecisionPolicy = DecisionPolicy()) {
        self.scorer = scorer
        self.policy = policy
    }

    public func decide(_ group: DuplicateGroup, items: [String: MediaItem]) -> GroupDecision {
        let members = group.memberIDs.compactMap { items[$0] }
        let ranked = scorer.ranked(members)
        let large = members.count > policy.largeGroupThreshold
        let keepCount: Int
        if group.isExactOnly { keepCount = policy.keepInExactGroup }
        else if large { keepCount = policy.keepInLargeGroup }
        else { keepCount = policy.keepInSmallGroup }

        var keep: [String] = []
        var delete: [String] = []
        for (i, r) in ranked.enumerated() {
            // Favourites are always kept, on top of the normal quota.
            if i < keepCount || r.item.isFavorite { keep.append(r.item.id) } else { delete.append(r.item.id) }
        }

        var flags = Set<FlagReason>()
        if large { flags.insert(.largeGroup) }
        if !group.isExactOnly, ranked.count > keepCount {
            let lastKept = ranked[keepCount - 1].score, firstOut = ranked[keepCount].score
            if lastKept - firstOut < policy.closeCallMargin { flags.insert(.closeCall) }
        }
        let scores = Dictionary(uniqueKeysWithValues: ranked.map { ($0.item.id, $0.score) })
        return GroupDecision(groupID: group.id, keep: keep, proposeDelete: delete, flags: flags, scores: scores)
    }
}
