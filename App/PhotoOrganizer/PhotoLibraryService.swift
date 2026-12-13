import Foundation
import Photos
import PhotoOrganizerCore

/// All PhotoKit access: permissions, fetching, change tracking and the user-confirmed writes.
final class PhotoLibraryService: NSObject, PHPhotoLibraryChangeObserver {
    struct Delta {
        var inserted: [String] = []
        /// Image content changed (edits). Metadata-only changes such as favouriting are ignored.
        var contentChanged: [String] = []
        var removed: [String] = []
        var isEmpty: Bool { inserted.isEmpty && contentChanged.isEmpty && removed.isEmpty }
    }

    var onChange: ((Delta) -> Void)?
    private var allAssets: PHFetchResult<PHAsset>?
    private let tokenKey = "PhotoOrganizer.changeToken"

    func requestAccess() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    func startObserving() {
        allAssets = PHAsset.fetchAssets(with: Self.allMediaOptions())
        PHPhotoLibrary.shared().register(self)
    }

    static func allMediaOptions() -> PHFetchOptions {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        return o
    }

    /// Identifiers of every photo and video, newest first.
    func allAssetIDs() -> [String] {
        let result = allAssets ?? PHAsset.fetchAssets(with: Self.allMediaOptions())
        var ids: [String] = []
        ids.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            if asset.mediaType == .image || asset.mediaType == .video { ids.append(asset.localIdentifier) }
        }
        return ids
    }

    func assets(withIDs ids: [String]) -> [PHAsset] {
        guard !ids.isEmpty else { return [] }
        var out: [PHAsset] = []
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    func userAlbums() -> [ExistingAlbum] {
        var albums: [ExistingAlbum] = []
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        collections.enumerateObjects { c, _, _ in
            var ids = Set<String>()
            PHAsset.fetchAssets(in: c, options: nil).enumerateObjects { a, _, _ in ids.insert(a.localIdentifier) }
            albums.append(ExistingAlbum(id: c.localIdentifier, title: c.localizedTitle ?? "", memberIDs: ids))
        }
        return albums
    }

    // MARK: Live changes while the app runs

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        guard let current = allAssets, let details = changeInstance.changeDetails(for: current) else { return }
        allAssets = details.fetchResultAfterChanges
        guard details.hasIncrementalChanges else {
            // Too many changes to describe; fall back to the persistent history.
            if let delta = changesSinceLastToken() { onChange?(delta) }
            return
        }
        var delta = Delta()
        delta.inserted = details.insertedObjects.map(\.localIdentifier)
        delta.removed = details.removedObjects.map(\.localIdentifier)
        delta.contentChanged = details.changedObjects.compactMap { asset in
            changeInstance.changeDetails(for: asset)?.assetContentChanged == true ? asset.localIdentifier : nil
        }
        if !delta.isEmpty { onChange?(delta) }
    }

    // MARK: Changes while the app was closed (persistent history, iOS 16+)

    func changesSinceLastToken() -> Delta? {
        guard let data = UserDefaults.standard.data(forKey: tokenKey),
              let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: PHPersistentChangeToken.self, from: data)
        else { return nil }
        do {
            var delta = Delta()
            let changes = try PHPhotoLibrary.shared().fetchPersistentChanges(since: token)
            changes.enumerateChanges { change, _ in
                guard let details = try? change.changeDetails(for: .asset) else { return }
                delta.inserted += details.insertedLocalIdentifiers
                delta.contentChanged += details.updatedLocalIdentifiers
                delta.removed += details.deletedLocalIdentifiers
            }
            // An item inserted then deleted in the same window only needs the delete.
            let removed = Set(delta.removed)
            delta.inserted = Array(Set(delta.inserted).subtracting(removed))
            delta.contentChanged = Array(Set(delta.contentChanged).subtracting(removed).subtracting(delta.inserted))
            return delta.isEmpty ? nil : delta
        } catch {
            // Token expired (history is limited): the caller falls back to a full "unanalysed" scan.
            return nil
        }
    }

    func saveCurrentToken() {
        let token = PHPhotoLibrary.shared().currentChangeToken
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) {
            UserDefaults.standard.set(data, forKey: tokenKey)
        }
    }

    // MARK: Writes. Each one is triggered by a user tap; deletion also shows the iOS prompt.

    func delete(_ ids: [String]) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets)
        }
    }

    func createAlbum(title: String, assetIDs: [String]) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            request.addAssets(assets)
        }
    }

    func add(assetIDs: [String], toAlbum albumID: String) async throws {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject
        else { return }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.addAssets(assets)
        }
    }
}
