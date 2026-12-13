import XCTest
@testable import PhotoOrganizerCore

final class DecisionTests: XCTestCase {
    func decide(_ items: [MediaItem], exact: Bool = false) -> GroupDecision {
        let g = DuplicateGroup(id: 1, memberIDs: Set(items.map(\.id)), isExactOnly: exact)
        return GroupDecider().decide(g, items: Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }))
    }

    func testSmallGroupKeepsBestOne() {
        let d = decide([photo("a", aesthetics: 0.9, sharpness: 0.9),
                        photo("b", aesthetics: 0.4, sharpness: 0.5),
                        photo("c", aesthetics: 0.2, sharpness: 0.2)])
        XCTAssertEqual(d.keep, ["a"])
        XCTAssertEqual(Set(d.proposeDelete), ["b", "c"])
        XCTAssertFalse(d.needsReview)
    }

    func testFiveIsStillSmall() {
        let items = (0..<5).map { photo("p\($0)", aesthetics: Double($0) / 5, sharpness: Double($0) / 5) }
        let d = decide(items)
        XCTAssertEqual(d.keep, ["p4"])
        XCTAssertFalse(d.flags.contains(.largeGroup))
    }

    func testMoreThanFiveKeepsTopThreeAndFlags() {
        let items = (0..<8).map { photo("p\($0)", aesthetics: Double($0) / 8, sharpness: Double($0) / 8) }
        let d = decide(items)
        XCTAssertEqual(d.keep, ["p7", "p6", "p5"])
        XCTAssertEqual(d.proposeDelete.count, 5)
        XCTAssertTrue(d.flags.contains(.largeGroup))
        XCTAssertTrue(d.needsReview)
    }

    func testFavouriteAlwaysKept() {
        let d = decide([photo("good", aesthetics: 0.9, sharpness: 0.9),
                        photo("fav", aesthetics: 0.1, sharpness: 0.1, favorite: true)])
        XCTAssertEqual(Set(d.keep), ["good", "fav"])
        XCTAssertTrue(d.proposeDelete.isEmpty)
    }

    func testExactGroupKeepsOneEvenWhenLarge() {
        let items = (0..<7).map { photo("e\($0)", aesthetics: 0.5) }
        let d = decide(items, exact: true)
        XCTAssertEqual(d.keep.count, 1)
        XCTAssertEqual(d.proposeDelete.count, 6)
        XCTAssertEqual(d.flags, [.largeGroup])
    }

    func testCloseCallIsFlagged() {
        let d = decide([photo("a", aesthetics: 0.80, sharpness: 0.8), photo("b", aesthetics: 0.79, sharpness: 0.8)])
        XCTAssertTrue(d.flags.contains(.closeCall))
    }

    func testTieBreaksOnResolution() {
        let d = decide([photo("small", aesthetics: 0.5, size: (1000, 1000)),
                        photo("big", aesthetics: 0.5, size: (4000, 3000))])
        XCTAssertEqual(d.keep, ["big"])
    }

    func testMissingSignalsAreNotPenalised() {
        let s = QualityScorer()
        let onlySharp = photo("a", sharpness: 1.0)
        // Only sharpness, resolution (1.0) and user signals (0) are known: (0.2 + 0.1) / 0.4 = 0.75
        XCTAssertEqual(s.score(onlySharp, maxPixelsInGroup: onlySharp.pixelCount), 0.75, accuracy: 1e-9)
    }

    func testUtilityPenalty() {
        let s = QualityScorer()
        var util = photo("u", aesthetics: 0.8)
        util.quality.isUtility = true
        let normal = photo("n", aesthetics: 0.8)
        XCTAssertLessThan(s.score(util, maxPixelsInGroup: util.pixelCount),
                          s.score(normal, maxPixelsInGroup: normal.pixelCount))
    }
}
