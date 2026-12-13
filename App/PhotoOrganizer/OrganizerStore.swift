import Foundation
import Photos
import PhotoOrganizerCore
import SwiftUI

/// App state: owns the engine, the PhotoKit service and the on-disk cache.
@MainActor
final class OrganizerStore: ObservableObject {
    /// One store for the app and the background task (a background launch may never build the UI).
    static let shared = OrganizerStore()

    @Published private(set) var authorization: PHAuthorizationStatus = .notDetermined
    @Published private(set) var queue: ReviewQueue?
    @Published private(set) var albumSuggestions: [NewAlbumSuggestion] = []
    @Published private(set) var progress: (done: Int, total: Int) = (0, 0)
    @Published private(set) var isScanning = false
    @Published var lastError: String?

    private var engine = OrganizerEngine()
    private let library = PhotoLibraryService()
    private let analyzer = MediaAnalyzer()
    private let cache = AnalysisCache()
    private var dismissedSuggestionKeys: Set<String> = []

    private var started = false

    private init() {}

    func start(scanNow: Bool = true) async {
        guard !started else { if scanNow { await scanUnanalysed() }; return }
        started = true
        BackgroundScanner.schedule()
        authorization = await library.requestAccess()
        guard authorization == .authorized || authorization == .limited else { return }
        library.onChange = { [weak self] change in Task { await self?.handle(change) } }
        library.startObserving()
        dismissedSuggestionKeys = cache.loadDismissed()
        // Restore everything analysed before, then catch up on what changed while the app was closed.
        let cached = cache.loadItems()
        if !cached.isEmpty { queue = engine.apply(LibraryChange(inserted: cached)) }
        await catchUp()
        if scanNow { await scanUnanalysed() }
    }

    /// Changes since the last saved history token (works across launches).
    func catchUp() async {
        guard let delta = library.changesSinceLastToken() else { return }
        await handle(delta)
    }

    /// Analyses every asset not yet in the cache, newest first, saving after each batch.
    func scanUnanalysed(timeBudget: TimeInterval? = nil) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }
        let deadline = timeBudget.map { Date().addingTimeInterval($0) }
        let pending = library.allAssetIDs().filter { engine.items[$0] == nil }
        progress = (engine.items.count, engine.items.count + pending.count)
        for batch in pending.chunked(into: 200) {
            if let d = deadline, Date() > d { break }
            if Task.isCancelled { break }
            let assets = library.assets(withIDs: batch)
            var analysed: [MediaItem] = []
            for asset in assets {
                if let item = try? await analyzer.analyse(asset) { analysed.append(item) }
            }
            queue = engine.apply(LibraryChange(inserted: analysed), existingAlbums: library.userAlbums())
            cache.save(Array(engine.items.values))
            progress.done += batch.count
        }
        refreshAlbumSuggestions()
        library.saveCurrentToken()
    }

    func handle(_ delta: PhotoLibraryService.Delta) async {
        var inserted: [MediaItem] = [], updated: [MediaItem] = []
        for asset in library.assets(withIDs: delta.inserted) {
            if let item = try? await analyzer.analyse(asset) { inserted.append(item) }
        }
        for asset in library.assets(withIDs: delta.contentChanged) {
            if let item = try? await analyzer.analyse(asset) { updated.append(item) }
        }
        queue = engine.apply(LibraryChange(inserted: inserted, updated: updated, removedIDs: delta.removed),
                             existingAlbums: library.userAlbums())
        cache.save(Array(engine.items.values))
        library.saveCurrentToken()
        refreshAlbumSuggestions()
    }

    func refreshAlbumSuggestions() {
        albumSuggestions = engine.newAlbumSuggestions(existing: library.userAlbums(), dismissedKeys: dismissedSuggestionKeys)
    }

    // MARK: Actions (every one is an explicit user tap)

    /// Deletes the given assets. iOS shows its own confirmation prompt; items go to Recently Deleted.
    func delete(_ ids: [String]) async {
        do {
            try await library.delete(ids)
            // The change observer will also report these; applying now keeps the UI snappy.
            queue = engine.apply(LibraryChange(removedIDs: ids))
            cache.save(Array(engine.items.values))
        } catch {
            lastError = error.localizedDescription // includes the user tapping "Don't Allow"
        }
    }

    func accept(_ suggestion: NewAlbumSuggestion, title: String) async {
        do {
            try await library.createAlbum(title: title, assetIDs: suggestion.itemIDs)
            dismissedSuggestionKeys.insert(suggestion.key)
            cache.saveDismissed(dismissedSuggestionKeys)
            refreshAlbumSuggestions()
        } catch { lastError = error.localizedDescription }
    }

    func dismiss(_ suggestion: NewAlbumSuggestion) {
        dismissedSuggestionKeys.insert(suggestion.key)
        cache.saveDismissed(dismissedSuggestionKeys)
        refreshAlbumSuggestions()
    }

    func file(_ suggestions: [FilingSuggestion]) async {
        do {
            for (albumID, group) in Dictionary(grouping: suggestions, by: \.albumID) {
                try await library.add(assetIDs: group.map(\.itemID), toAlbum: albumID)
            }
        } catch { lastError = error.localizedDescription }
    }

    func item(_ id: String) -> MediaItem? { engine.items[id] }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
