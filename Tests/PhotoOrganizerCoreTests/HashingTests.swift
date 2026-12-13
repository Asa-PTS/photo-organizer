import XCTest
@testable import PhotoOrganizerCore

final class HashingTests: XCTestCase {
    func testIdenticalImagesHashEqual() {
        XCTAssertEqual(PerceptualHash.dHash(gradient()), PerceptualHash.dHash(gradient()))
    }

    func testResizedCopyHashesClose() {
        let big = gradient(width: 128, height: 96)
        let small = gradient(width: 64, height: 48)
        XCTAssertLessThanOrEqual(PerceptualHash.distance(PerceptualHash.dHash(big), PerceptualHash.dHash(small)), 4)
    }

    func testBrightnessShiftKeepsHash() {
        let a = PerceptualHash.dHash(gradient())
        let b = PerceptualHash.dHash(gradient(offset: 20))
        XCTAssertLessThanOrEqual(PerceptualHash.distance(a, b), 6)
    }

    func testDifferentImagesHashFar() {
        let a = PerceptualHash.dHash(gradient())
        let b = PerceptualHash.dHash(gradient(reversed: true))
        XCTAssertGreaterThan(PerceptualHash.distance(a, b), 20)
    }

    func testSharpnessFlatVsDetailed() {
        let flat = GrayImage(width: 32, height: 32, pixels: [UInt8](repeating: 128, count: 1024))
        let checker = GrayImage(width: 32, height: 32, pixels: (0..<1024).map { (($0 % 32) + ($0 / 32)) % 2 == 0 ? 0 : 255 })
        XCTAssertEqual(ImageMetrics.sharpness(flat), 0, accuracy: 1e-9)
        XCTAssertGreaterThan(ImageMetrics.sharpness(checker), 0.99)
    }

    func testClippedFraction() {
        let img = GrayImage(width: 2, height: 2, pixels: [0, 255, 128, 128])
        XCTAssertEqual(ImageMetrics.clippedFraction(img), 0.5, accuracy: 1e-9)
    }

    func testBKTreeSearchAndRemove() {
        var tree = BKTree()
        let base: UInt64 = 0xF0F0_F0F0_0F0F_0F0F
        tree.insert(base, id: "a")
        tree.insert(flip(base, bits: 3), id: "b")
        tree.insert(flip(base, bits: 12), id: "c")
        tree.insert(~base, id: "d")
        XCTAssertEqual(Set(tree.search(base, maxDistance: 10).map(\.id)), ["a", "b"])
        XCTAssertTrue(tree.remove(flip(base, bits: 3), id: "b"))
        XCTAssertEqual(Set(tree.search(base, maxDistance: 10).map(\.id)), ["a"])
        XCTAssertEqual(Set(tree.search(base, maxDistance: 12).map(\.id)), ["a", "c"])
        XCTAssertEqual(tree.count, 3)
    }

    func testBKTreeMatchesBruteForce() {
        var rng = SystemRandomNumberGenerator()
        var tree = BKTree()
        var all: [(UInt64, String)] = []
        for i in 0..<500 {
            let h = UInt64.random(in: .min ... .max, using: &rng)
            tree.insert(h, id: "\(i)"); all.append((h, "\(i)"))
        }
        for _ in 0..<20 {
            let q = all.randomElement()!.0
            let expected = Set(all.filter { PerceptualHash.distance($0.0, q) <= 24 }.map(\.1))
            XCTAssertEqual(Set(tree.search(q, maxDistance: 24).map(\.id)), expected)
        }
    }
}
