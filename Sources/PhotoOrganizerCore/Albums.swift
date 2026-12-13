import Foundation

/// An album that already exists in the user's library.
public struct ExistingAlbum: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var memberIDs: Set<String>
    public init(id: String, title: String, memberIDs: Set<String>) {
        self.id = id
        self.title = title
        self.memberIDs = memberIDs
    }
}

public struct AlbumConfig: Sendable {
    /// Albums smaller than this have no reliable profile and get no filing suggestions.
    public var minAlbumSizeForProfile = 5
    public var topLabelsPerAlbum = 5
    /// Feature-print distance from the album centroid to suggest filing.
    public var filingDistance = 0.30
    /// Minimum Vision label confidence counted.
    public var labelConfidence: Float = 0.6
    /// Minimum items with a label before it becomes a theme album suggestion.
    public var minThemeSize = 30
    /// Event suggestions: at least this many items, or this many days, or this far from home.
    public var minEventItems = 20
    public var minEventDays = 2
    public var tripDistanceKm = 100.0
    public init() {}
}

/// Summary of an existing album used to decide whether new items belong in it.
public struct AlbumProfile: Sendable {
    public let albumID: String
    public let centroid: [Float]
    public let topLabels: Set<String>
}

public struct FilingSuggestion: Hashable, Sendable {
    public let itemID: String
    public let albumID: String
    public let distance: Double
}

public enum AlbumSuggestionKind: Hashable, Sendable {
    case trip
    case event
    case theme(label: String)
}

public struct NewAlbumSuggestion: Hashable, Sendable {
    /// Stable key so a dismissed suggestion is never offered again.
    public let key: String
    public let kind: AlbumSuggestionKind
    /// Provisional title. The app replaces trip/event titles with a reverse-geocoded place name.
    public let title: String
    public let itemIDs: [String]
    public let start: Date?
    public let end: Date?
    public let centroid: GeoPoint?
}

public struct AlbumOrganizer: Sendable {
    public var config: AlbumConfig
    public init(config: AlbumConfig = AlbumConfig()) { self.config = config }

    public func profile(for album: ExistingAlbum, items: [String: MediaItem]) -> AlbumProfile? {
        let members = album.memberIDs.compactMap { items[$0] }
        guard members.count >= config.minAlbumSizeForProfile,
              let centroid = VectorMath.centroid(members.compactMap(\.featurePrint)) else { return nil }
        var counts: [String: Int] = [:]
        for m in members {
            for (label, conf) in m.labels where conf >= config.labelConfidence { counts[label, default: 0] += 1 }
        }
        let top = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(config.topLabelsPerAlbum).map(\.key)
        return AlbumProfile(albumID: album.id, centroid: centroid, topLabels: Set(top))
    }

    /// Suggests existing albums for each candidate item. An item gets at most one suggestion: the closest album.
    public func filingSuggestions(for candidates: [MediaItem], albums: [ExistingAlbum],
                                  items: [String: MediaItem]) -> [FilingSuggestion] {
        let profiles = albums.compactMap { profile(for: $0, items: items) }
        let membership = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0.memberIDs) })
        var out: [FilingSuggestion] = []
        for item in candidates {
            guard let fp = item.featurePrint else { continue }
            let itemLabels = Set(item.labels.filter { $0.value >= config.labelConfidence }.keys)
            var best: FilingSuggestion?
            for p in profiles {
                if membership[p.albumID]?.contains(item.id) == true { continue }
                guard !itemLabels.isDisjoint(with: p.topLabels),
                      let d = VectorMath.distance(fp, p.centroid), d < config.filingDistance else { continue }
                if best == nil || d < best!.distance {
                    best = FilingSuggestion(itemID: item.id, albumID: p.albumID, distance: d)
                }
            }
            if let b = best { out.append(b) }
        }
        return out
    }

    /// Suggests new albums: trips and big events from time/location clusters, and themes from scene labels.
    public func newAlbumSuggestions(items: [MediaItem], existing: [ExistingAlbum],
                                    dismissedKeys: Set<String> = []) -> [NewAlbumSuggestion] {
        var out: [NewAlbumSuggestion] = []
        let home = EventClusterer.homeLocation(items)
        let existingTitles = Set(existing.map { $0.title.lowercased() })
        let alreadyFiled = existing.reduce(into: Set<String>()) { $0.formUnion($1.memberIDs) }

        for event in EventClusterer().cluster(items) {
            var farKm = 0.0
            if let c = event.centroid, let h = home { farKm = c.distanceKm(to: h) }
            let isTrip = farKm > config.tripDistanceKm
            guard isTrip || event.itemIDs.count >= config.minEventItems || event.dayCount >= config.minEventDays else { continue }
            // Skip events the user already made an album for (most items already in one album).
            let filedShare = Double(event.itemIDs.filter(alreadyFiled.contains).count) / Double(event.itemIDs.count)
            if filedShare >= 0.8 { continue }
            let key = "event:\(Int(event.start.timeIntervalSince1970))"
            if dismissedKeys.contains(key) { continue }
            out.append(NewAlbumSuggestion(key: key, kind: isTrip ? .trip : .event,
                                          title: (isTrip ? "Trip, " : "Event, ") + Self.monthYear(event.start),
                                          itemIDs: event.itemIDs, start: event.start, end: event.end,
                                          centroid: event.centroid))
        }

        var byLabel: [String: [String]] = [:]
        for item in items {
            for (label, conf) in item.labels where conf >= config.labelConfidence { byLabel[label, default: []].append(item.id) }
        }
        for (label, ids) in byLabel.sorted(by: { $0.key < $1.key }) where ids.count >= config.minThemeSize {
            let title = label.replacingOccurrences(of: "_", with: " ").capitalized
            let key = "theme:\(label)"
            if dismissedKeys.contains(key) || existingTitles.contains(title.lowercased()) { continue }
            out.append(NewAlbumSuggestion(key: key, kind: .theme(label: label), title: title,
                                          itemIDs: ids.sorted(), start: nil, end: nil, centroid: nil))
        }
        return out
    }

    static func monthYear(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "MMMM yyyy"
        return f.string(from: d)
    }
}
