import Foundation
@testable import PhotoOrganizerCore

let t0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 00:00 UTC

/// Feature print helper: a unit-ish vector pointing along `axis`, nudged by `jitter`.
func fp(_ axis: Int, jitter: Float = 0, dims: Int = 16) -> [Float] {
    var v = [Float](repeating: 0, count: dims)
    v[axis % dims] = 1
    v[(axis + 1) % dims] = jitter
    return v
}

/// Flip `bits` low bits of a hash.
func flip(_ h: UInt64, bits: Int) -> UInt64 {
    var out = h
    for i in 0..<bits { out ^= (1 << UInt64(i)) }
    return out
}

func photo(_ id: String, minutes: Double = 0, hash: UInt64? = nil, feature: [Float]? = nil,
           aesthetics: Double? = nil, sharpness: Double? = nil, favorite: Bool = false,
           burst: String? = nil, size: (Int, Int) = (4032, 3024), location: GeoPoint? = nil,
           labels: [String: Float] = [:], at base: Date = t0) -> MediaItem {
    MediaItem(id: id, kind: .photo, captureDate: base.addingTimeInterval(minutes * 60), location: location,
              pixelWidth: size.0, pixelHeight: size.1, burstID: burst, isFavorite: favorite,
              perceptualHash: hash, featurePrint: feature, labels: labels,
              quality: QualitySignals(aesthetics: aesthetics, sharpness: sharpness))
}

/// Synthetic greyscale gradient image with optional noise pattern.
func gradient(width: Int = 64, height: Int = 48, reversed: Bool = false, offset: Int = 0) -> GrayImage {
    var px = [UInt8](repeating: 0, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            let base = (x * 255 / (width - 1) + (y * 37) % 50 + offset)
            px[y * width + x] = UInt8(clamping: reversed ? 255 - base : base)
        }
    }
    return GrayImage(width: width, height: height, pixels: px)
}
