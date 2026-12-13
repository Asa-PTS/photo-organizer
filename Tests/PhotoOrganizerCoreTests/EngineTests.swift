import XCTest
@testable import PhotoOrganizerCore

final class EngineTests: XCTestCase {
    let h: UInt64 = 0x1234_5678_9ABC_DEF0

    func testInitialScanThenNewPhotosGrowGroupPastFive() {
        var engine = OrganizerEngine()
        let initial = (0..<5).map { photo("s\($0)", minutes: Double($0), hash: flip(h, bits: $0), aesthetics: Double($0) / 10) }
            + [photo("other", minutes: 300, hash: ~h)]
        var q = engine.apply(LibraryChange(inserted: initial))
        XCTAssertEqual(q.decisions.count, 1)
        XCTAssertEqual(q.decisions[0].keep.count, 1)
        XCTAssertFalse(q.decisions[0].flags.contains(.largeGroup))

        // The user takes two more shots of the same scene.
        q = engine.apply(LibraryChange(inserted: [photo("s5", minutes: 6, hash: h, aesthetics: 0.95),
                                                  photo("s6", minutes: 7, hash: h, aesthetics: 0.05)]))
        XCTAssertEqual(q.decisions.count, 1)
        XCTAssertEqual(q.changedGroupIDs, [q.decisions[0].groupID])
        XCTAssertEqual(q.decisions[0].keep.count, 3)
        XCTAssertEqual(q.decisions[0].keep.first, "s5")
        XCTAssertTrue(q.decisions[0].flags.contains(.largeGroup))
        XCTAssertEqual(q.proposedDeletionCount, 4)
    }

    func testDeletingConfirmedItemsShrinksGroups() {
        var engine = OrganizerEngine()
        let items = (0..<3).map { photo("p\($0)", minutes: Double($0), hash: h, aesthetics: Double($0) / 3) }
        let q = engine.apply(LibraryChange(inserted: items))
        let toDelete = q.decisions[0].proposeDelete
        let after = engine.apply(LibraryChange(removedIDs: toDelete))
        XCTAssertTrue(after.decisions.isEmpty)
        XCTAssertEqual(engine.items.count, 1)
    }

    func testNewPhotoFiledIntoAlbum() {
        var engine = OrganizerEngine()
        let members = (0..<6).map { photo("m\($0)", minutes: Double($0) * 1000, feature: fp(3, jitter: Float($0) * 0.02), labels: ["food": 0.9]) }
        _ = engine.apply(LibraryChange(inserted: members))
        let album = ExistingAlbum(id: "food", title: "Food", memberIDs: Set(members.map(\.id)))
        let q = engine.apply(LibraryChange(inserted: [photo("lunch", minutes: 99_999, feature: fp(3, jitter: 0.04), labels: ["food": 0.95])]),
                             existingAlbums: [album])
        XCTAssertEqual(q.filingSuggestions.map(\.albumID), ["food"])
    }

    func testLargeLibraryPerformanceSmoke() {
        var items: [MediaItem] = []
        var rng = SystemRandomNumberGenerator()
        for i in 0..<5000 {
            items.append(photo("i\(i)", minutes: Double(i) * 7, hash: UInt64.random(in: .min ... .max, using: &rng),
                               feature: (0..<64).map { _ in Float.random(in: 0...1, using: &rng) }))
        }
        var engine = OrganizerEngine()
        let start = Date()
        _ = engine.apply(LibraryChange(inserted: items))
        let elapsed = Date().timeIntervalSince(start)
        print("5,000 items indexed in \(String(format: "%.2f", elapsed)) s")
        XCTAssertLessThan(elapsed, 60)
    }
}
