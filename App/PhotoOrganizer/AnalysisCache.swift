import Foundation
import PhotoOrganizerCore

/// Stores analysis results in Application Support so the library is only analysed once.
/// v1 uses a JSON file; move to SwiftData/SQLite if libraries over ~50k items load slowly.
struct AnalysisCache {
    private let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoOrganizer", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private var itemsURL: URL { dir.appendingPathComponent("items.json") }
    private var dismissedURL: URL { dir.appendingPathComponent("dismissed.json") }

    func loadItems() -> [MediaItem] {
        guard let data = try? Data(contentsOf: itemsURL) else { return [] }
        return (try? JSONDecoder().decode([MediaItem].self, from: data)) ?? []
    }

    func save(_ items: [MediaItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: itemsURL, options: .atomic)
    }

    func loadDismissed() -> Set<String> {
        guard let data = try? Data(contentsOf: dismissedURL) else { return [] }
        return (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
    }

    func saveDismissed(_ keys: Set<String>) {
        guard let data = try? JSONEncoder().encode(keys) else { return }
        try? data.write(to: dismissedURL, options: .atomic)
    }
}
