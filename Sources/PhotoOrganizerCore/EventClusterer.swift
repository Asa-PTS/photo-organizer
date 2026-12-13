import Foundation

public struct EventCluster: Hashable, Sendable {
    public let itemIDs: [String]
    public let start: Date
    public let end: Date
    public let centroid: GeoPoint?

    public var dayCount: Int {
        let cal = Calendar(identifier: .gregorian)
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: end)).day ?? 0
        return days + 1
    }
}

public struct EventConfig: Sendable {
    /// Start a new event after this much time with no photos.
    public var maxGap: TimeInterval = 6 * 3600
    /// Start a new event when consecutive items are this far apart.
    public var maxJumpKm = 50.0
    public init() {}
}

/// Splits a library into events by time gaps and location jumps.
public struct EventClusterer: Sendable {
    public var config: EventConfig
    public init(config: EventConfig = EventConfig()) { self.config = config }

    public func cluster(_ items: [MediaItem]) -> [EventCluster] {
        let dated = items.filter { $0.captureDate != nil }.sorted { $0.captureDate! < $1.captureDate! }
        var events: [EventCluster] = []
        var current: [MediaItem] = []
        var lastLocation: GeoPoint?

        func close() {
            guard let first = current.first, let last = current.last else { return }
            let locs = current.compactMap(\.location)
            let centroid = locs.isEmpty ? nil : GeoPoint(
                latitude: locs.map(\.latitude).reduce(0, +) / Double(locs.count),
                longitude: locs.map(\.longitude).reduce(0, +) / Double(locs.count))
            events.append(EventCluster(itemIDs: current.map(\.id), start: first.captureDate!,
                                       end: last.captureDate!, centroid: centroid))
            current = []
            lastLocation = nil
        }

        for item in dated {
            if let prev = current.last {
                let gap = item.captureDate!.timeIntervalSince(prev.captureDate!)
                let jumped = item.location.flatMap { loc in lastLocation.map { loc.distanceKm(to: $0) > config.maxJumpKm } } ?? false
                if gap > config.maxGap || jumped { close() }
            }
            current.append(item)
            if let loc = item.location { lastLocation = loc }
        }
        close()
        return events
    }

    /// The location the user shoots from most: the most populated ~11 km grid cell (0.1°).
    public static func homeLocation(_ items: [MediaItem]) -> GeoPoint? {
        var cells: [String: (count: Int, lat: Double, lon: Double)] = [:]
        for loc in items.compactMap(\.location) {
            let key = "\((loc.latitude * 10).rounded()),\((loc.longitude * 10).rounded())"
            let c = cells[key] ?? (0, 0, 0)
            cells[key] = (c.count + 1, c.lat + loc.latitude, c.lon + loc.longitude)
        }
        guard let best = cells.sorted(by: { $0.key < $1.key })
            .max(by: { $0.value.count < $1.value.count })?.value else { return nil }
        return GeoPoint(latitude: best.lat / Double(best.count), longitude: best.lon / Double(best.count))
    }
}
