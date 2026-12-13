import XCTest
@testable import PhotoOrganizerCore

final class AlbumTests: XCTestCase {
    let home = GeoPoint(latitude: 40.71, longitude: -74.00)   // New York
    let lisbon = GeoPoint(latitude: 38.72, longitude: -9.14)

    func testHaversine() {
        XCTAssertEqual(home.distanceKm(to: lisbon), 5420, accuracy: 30)
    }

    func testEventsSplitOnGapAndJump() {
        let items = [
            photo("a", minutes: 0, location: home), photo("b", minutes: 60, location: home),
            photo("c", minutes: 60 * 10, location: home),                 // 9 h gap -> new event
            photo("d", minutes: 60 * 10 + 5, location: lisbon),           // 5,400 km jump -> new event
        ]
        let events = EventClusterer().cluster(items)
        XCTAssertEqual(events.map(\.itemIDs), [["a", "b"], ["c"], ["d"]])
    }

    func testTripSuggestedAwayFromHome() {
        var items = (0..<40).map { photo("h\($0)", minutes: Double($0) * 60 * 24, location: home) } // daily at home
        let trip = t0.addingTimeInterval(86400 * 100)
        items += (0..<8).map { photo("t\($0)", minutes: Double($0) * 30, location: lisbon, at: trip) }
        let s = AlbumOrganizer().newAlbumSuggestions(items: items, existing: [])
        let trips = s.filter { $0.kind == .trip }
        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips.first?.itemIDs.count, 8)
        XCTAssertEqual(trips.first?.title, "Trip, April 2026")
    }

    func testDismissedAndAlreadyFiledEventsSkipped() {
        let trip = t0.addingTimeInterval(86400 * 100)
        let items = [photo("anchor", location: home)] + (0..<30).map { photo("t\($0)", minutes: Double($0), location: home, at: trip) }
        let org = AlbumOrganizer()
        let first = org.newAlbumSuggestions(items: items, existing: [])
        XCTAssertEqual(first.count, 1)
        XCTAssertTrue(org.newAlbumSuggestions(items: items, existing: [], dismissedKeys: [first[0].key]).isEmpty)
        let album = ExistingAlbum(id: "A", title: "Party", memberIDs: Set((0..<30).map { "t\($0)" }))
        XCTAssertTrue(org.newAlbumSuggestions(items: items, existing: [album]).isEmpty)
    }

    func testThemeSuggestion() {
        let dogs = (0..<30).map { photo("d\($0)", minutes: Double($0) * 60 * 24 * 3, labels: ["dog": 0.9]) }
        let weak = (0..<30).map { photo("w\($0)", minutes: Double($0) * 60 * 24 * 3 + 1, labels: ["cat": 0.3]) }
        let s = AlbumOrganizer().newAlbumSuggestions(items: dogs + weak, existing: [])
        XCTAssertEqual(s.filter { if case .theme = $0.kind { return true }; return false }.map(\.title), ["Dog"])
        let existing = ExistingAlbum(id: "x", title: "dog", memberIDs: [])
        XCTAssertTrue(AlbumOrganizer().newAlbumSuggestions(items: dogs, existing: [existing])
            .filter { if case .theme = $0.kind { return true }; return false }.isEmpty)
    }

    func testFilingIntoExistingAlbum() {
        let members = (0..<6).map { photo("m\($0)", feature: fp(0, jitter: Float($0) * 0.02), labels: ["beach": 0.9]) }
        let album = ExistingAlbum(id: "beach", title: "Beach", memberIDs: Set(members.map(\.id)))
        let match = photo("new1", feature: fp(0, jitter: 0.05), labels: ["beach": 0.8])
        let wrongLabel = photo("new2", feature: fp(0, jitter: 0.05), labels: ["food": 0.9])
        let far = photo("new3", feature: fp(7), labels: ["beach": 0.9])
        let all = Dictionary(uniqueKeysWithValues: (members + [match, wrongLabel, far]).map { ($0.id, $0) })
        let s = AlbumOrganizer().filingSuggestions(for: [match, wrongLabel, far, members[0]], albums: [album], items: all)
        XCTAssertEqual(s.map(\.itemID), ["new1"])
        XCTAssertEqual(s.first?.albumID, "beach")
    }

    func testSmallAlbumsGetNoProfile() {
        let members = (0..<4).map { photo("m\($0)", feature: fp(0)) }
        let album = ExistingAlbum(id: "a", title: "A", memberIDs: Set(members.map(\.id)))
        XCTAssertNil(AlbumOrganizer().profile(for: album, items: Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) })))
    }
}
