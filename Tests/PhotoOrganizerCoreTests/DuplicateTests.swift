import XCTest
@testable import PhotoOrganizerCore

final class DuplicateTests: XCTestCase {
    let h: UInt64 = 0xA5A5_5A5A_3C3C_C3C3

    func groups(_ items: [MediaItem]) -> [Set<String>] {
        var t = DuplicateTracker()
        for i in items { t.insert(i) }
        return t.groups.values.map(\.memberIDs).sorted { $0.min()! < $1.min()! }
    }

    func testExactDuplicatesDifferentDays() {
        var t = DuplicateTracker()
        t.insert(photo("a", minutes: 0, hash: h))
        t.insert(photo("b", minutes: 60 * 24 * 90, hash: h))
        XCTAssertEqual(t.groups.count, 1)
        XCTAssertTrue(t.groups.values.first!.isExactOnly)
    }

    func testSameHashDifferentSizeIsNearNotExact() {
        var t = DuplicateTracker()
        t.insert(photo("a", hash: h))
        t.insert(photo("b", minutes: 1, hash: h, size: (1200, 900)))
        XCTAssertEqual(t.groups.count, 1)
        XCTAssertFalse(t.groups.values.first!.isExactOnly)
    }

    func testCandidateHashNeedsTimeWindow() {
        let far = photo("b", minutes: 60 * 24, hash: flip(h, bits: 8))
        XCTAssertTrue(groups([photo("a", hash: h), far]).isEmpty)
        let near = photo("b", minutes: 5, hash: flip(h, bits: 8))
        XCTAssertEqual(groups([photo("a", hash: h), near]), [["a", "b"]])
    }

    func testFeaturePrintVetoesHashCandidate() {
        let a = photo("a", hash: h, feature: fp(0))
        let b = photo("b", minutes: 2, hash: flip(h, bits: 8), feature: fp(5))
        XCTAssertTrue(groups([a, b]).isEmpty)
    }

    func testFeaturePrintFindsSimilarWithDifferentHash() {
        let a = photo("a", hash: h, feature: fp(0))
        let b = photo("b", minutes: 1, hash: ~h, feature: fp(0, jitter: 0.1))
        XCTAssertEqual(groups([a, b]), [["a", "b"]])
    }

    func testBurstGroupsWithoutHashes() {
        let items = (0..<4).map { photo("b\($0)", minutes: Double($0) / 60, burst: "B1") }
        XCTAssertEqual(groups(items), [["b0", "b1", "b2", "b3"]])
    }

    func testTransitiveGroupingAndMergingGroups() {
        var t = DuplicateTracker()
        t.insert(photo("a", minutes: 0, feature: fp(0)))
        t.insert(photo("c", minutes: 2, feature: fp(0, jitter: 0.5)))
        XCTAssertTrue(t.groups.isEmpty, "a and c too far apart on their own")
        t.insert(photo("b", minutes: 1, feature: fp(0, jitter: 0.25)))
        XCTAssertEqual(t.groups.values.map(\.memberIDs), [["a", "b", "c"]])
    }

    func testVideosNeverGroupWithPhotos() {
        let v = MediaItem(id: "v", kind: .video, captureDate: t0, duration: 10, perceptualHash: h, featurePrint: fp(0))
        XCTAssertTrue(groups([photo("p", hash: h, feature: fp(0)), v]).isEmpty)
    }

    func testExactVideoDuplicates() {
        let frames: [UInt64] = [1, 2, 3, 4, 5].map { h &* $0 }
        let v1 = MediaItem(id: "v1", kind: .video, captureDate: t0, duration: 12.0, frameHashes: frames)
        let v2 = MediaItem(id: "v2", kind: .video, captureDate: t0.addingTimeInterval(86400 * 30),
                           duration: 12.05, frameHashes: frames.map { flip($0, bits: 2) })
        var t = DuplicateTracker()
        t.insert(v1); t.insert(v2)
        XCTAssertEqual(t.groups.count, 0, "no shared hash or time window, so no candidate")
        // Exact video matches are found through the BK-tree when the app stores the middle frame as perceptualHash.
        var a = v1; a.perceptualHash = frames[2]
        var b = v2; b.perceptualHash = flip(frames[2], bits: 2)
        var t2 = DuplicateTracker()
        t2.insert(a); t2.insert(b)
        XCTAssertEqual(t2.groups.values.first?.isExactOnly, true)
    }

    func testRemovalSplitsGroup() {
        var t = DuplicateTracker()
        t.insert(photo("a", minutes: 0, feature: fp(0)))
        t.insert(photo("b", minutes: 1, feature: fp(0, jitter: 0.25)))
        t.insert(photo("c", minutes: 2, feature: fp(0, jitter: 0.5)))
        t.insert(photo("x", minutes: 3, hash: h))
        t.insert(photo("y", minutes: 3, hash: h))
        XCTAssertEqual(t.groups.count, 2)
        let touched = t.remove(id: "b")
        XCTAssertFalse(touched.isEmpty)
        XCTAssertEqual(t.groups.values.map(\.memberIDs).sorted { $0.min()! < $1.min()! }, [["x", "y"]])
        XCTAssertNil(t.group(containing: "a"))
    }

    func testUpdateReinsertsItem() {
        var t = DuplicateTracker()
        t.insert(photo("a", hash: h))
        t.insert(photo("b", minutes: 1, hash: h))
        XCTAssertEqual(t.groups.count, 1)
        t.insert(photo("b", minutes: 1, hash: ~h)) // user edited b heavily
        XCTAssertTrue(t.groups.isEmpty)
        XCTAssertEqual(t.index.items.count, 2)
    }

    func testIncrementalEqualsBatchOnRandomLibrary() {
        // Many items with clustered hashes; inserting in a different order must give the same partition.
        var items: [MediaItem] = []
        for c in 0..<20 {
            let base = UInt64(c) &* 0x9E37_79B9_7F4A_7C15
            for k in 0..<(c % 7 + 1) {
                items.append(photo("c\(c)-\(k)", minutes: Double(c * 600 + k), hash: flip(base, bits: k % 3)))
            }
        }
        let forward = Set(groups(items))
        let backward = Set(groups(items.reversed()))
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.count, items.isEmpty ? 0 : Set(items.map { $0.id.split(separator: "-")[0] }).count - 3)
    }
}
