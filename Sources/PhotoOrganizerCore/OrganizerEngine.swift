import Foundation

/// What changed in the library since the last run (from PhotoKit change details or persistent history).
public struct LibraryChange: Sendable {
    public var inserted: [MediaItem]
    public var updated: [MediaItem]
    public var removedIDs: [String]
    public init(inserted: [MediaItem] = [], updated: [MediaItem] = [], removedIDs: [String] = []) {
        self.inserted = inserted
        self.updated = updated
        self.removedIDs = removedIDs
    }
}

public struct ReviewQueue: Sendable {
    /// Every duplicate group with its keep/delete proposal.
    public var decisions: [GroupDecision]
    /// Groups created or changed by the last update, for the "new" badge.
    public var changedGroupIDs: Set<Int>
    public var filingSuggestions: [FilingSuggestion]

    public var needsReview: [GroupDecision] { decisions.filter(\.needsReview) }
    public var proposedDeletionCount: Int { decisions.reduce(0) { $0 + $1.proposeDelete.count } }
}

/// Facade the iOS app talks to. Pure Swift: no PhotoKit or Vision, so it is unit-testable anywhere.
public struct OrganizerEngine: Sendable {
    public private(set) var tracker: DuplicateTracker
    public var decider: GroupDecider
    public var albums: AlbumOrganizer

    public init(duplicateConfig: DuplicateConfig = DuplicateConfig(), decider: GroupDecider = GroupDecider(),
                albums: AlbumOrganizer = AlbumOrganizer()) {
        tracker = DuplicateTracker(config: duplicateConfig)
        self.decider = decider
        self.albums = albums
    }

    public var items: [String: MediaItem] { tracker.index.items }

    /// Applies a batch of changes (the initial scan is just a big batch of inserts).
    public mutating func apply(_ change: LibraryChange, existingAlbums: [ExistingAlbum] = []) -> ReviewQueue {
        var touched = Set<Int>()
        for id in change.removedIDs { touched.formUnion(tracker.remove(id: id)) }
        for item in change.updated { touched.formUnion(tracker.insert(item)) }
        for item in change.inserted { touched.formUnion(tracker.insert(item)) }
        let live = touched.filter { tracker.groups[$0] != nil }
        let filing = albums.filingSuggestions(for: change.inserted + change.updated,
                                              albums: existingAlbums, items: items)
        return ReviewQueue(decisions: allDecisions(), changedGroupIDs: live, filingSuggestions: filing)
    }

    public func allDecisions() -> [GroupDecision] {
        tracker.groups.values.sorted { $0.id < $1.id }.map { decider.decide($0, items: items) }
    }

    public func newAlbumSuggestions(existing: [ExistingAlbum], dismissedKeys: Set<String> = []) -> [NewAlbumSuggestion] {
        albums.newAlbumSuggestions(items: Array(items.values), existing: existing, dismissedKeys: dismissedKeys)
    }
}
