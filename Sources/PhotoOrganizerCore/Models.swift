import Foundation

/// Kind of media. Live Photos are analysed through their still image and are never split.
public enum MediaKind: String, Codable, Sendable {
    case photo
    case livePhoto
    case video

    /// Photos and Live Photos can be compared with each other; videos only with videos.
    var isStill: Bool { self != .video }
}

public struct GeoPoint: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in kilometres (haversine).
    public func distanceKm(to other: GeoPoint) -> Double {
        let r = 6371.0
        let dLat = (other.latitude - latitude) * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(latitude * .pi / 180) * cos(other.latitude * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }
}

/// Image-quality signals produced by the on-device analyzer. Any can be missing.
public struct QualitySignals: Codable, Hashable, Sendable {
    /// Vision aesthetics overall score, mapped to 0...1.
    public var aesthetics: Double?
    /// Vision flags screenshots, receipts and similar "utility" images.
    public var isUtility: Bool
    /// Normalised sharpness 0...1 (see `ImageMetrics.sharpness`).
    public var sharpness: Double?
    /// Average face capture quality 0...1, nil when there are no faces.
    public var faceQuality: Double?
    /// Fraction of pixels clipped to pure black or white, 0...1.
    public var clippedFraction: Double?

    public init(aesthetics: Double? = nil, isUtility: Bool = false, sharpness: Double? = nil,
                faceQuality: Double? = nil, clippedFraction: Double? = nil) {
        self.aesthetics = aesthetics
        self.isUtility = isUtility
        self.sharpness = sharpness
        self.faceQuality = faceQuality
        self.clippedFraction = clippedFraction
    }
}

/// Everything the engine knows about one asset. Built by the iOS analyzer from PhotoKit + Vision.
public struct MediaItem: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var kind: MediaKind
    public var captureDate: Date?
    public var location: GeoPoint?
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var fileSize: Int?
    /// Seconds, videos only.
    public var duration: Double?
    public var burstID: String?
    public var isBurstPick: Bool
    public var isFavorite: Bool
    public var isEdited: Bool
    /// 64-bit difference hash of the still image (photos / Live Photos).
    public var perceptualHash: UInt64?
    /// Difference hashes of frames sampled at 10/30/50/70/90 % (videos).
    public var frameHashes: [UInt64]?
    /// Vision feature print (for videos: average over sampled frames).
    public var featurePrint: [Float]?
    /// Vision scene classification labels with confidence 0...1.
    public var labels: [String: Float]
    public var quality: QualitySignals

    public init(id: String, kind: MediaKind = .photo, captureDate: Date? = nil, location: GeoPoint? = nil,
                pixelWidth: Int = 4032, pixelHeight: Int = 3024, fileSize: Int? = nil, duration: Double? = nil,
                burstID: String? = nil, isBurstPick: Bool = false, isFavorite: Bool = false, isEdited: Bool = false,
                perceptualHash: UInt64? = nil, frameHashes: [UInt64]? = nil, featurePrint: [Float]? = nil,
                labels: [String: Float] = [:], quality: QualitySignals = QualitySignals()) {
        self.id = id
        self.kind = kind
        self.captureDate = captureDate
        self.location = location
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSize = fileSize
        self.duration = duration
        self.burstID = burstID
        self.isBurstPick = isBurstPick
        self.isFavorite = isFavorite
        self.isEdited = isEdited
        self.perceptualHash = perceptualHash
        self.frameHashes = frameHashes
        self.featurePrint = featurePrint
        self.labels = labels
        self.quality = quality
    }

    public var pixelCount: Int { pixelWidth * pixelHeight }
}

enum VectorMath {
    /// Euclidean distance; returns nil when lengths differ or a vector is empty.
    static func distance(_ a: [Float], _ b: [Float]) -> Double? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        var sum: Double = 0
        for i in 0..<a.count {
            let d = Double(a[i] - b[i])
            sum += d * d
        }
        return sum.squareRoot()
    }

    static func centroid(_ vectors: [[Float]]) -> [Float]? {
        guard let n = vectors.first?.count, n > 0 else { return nil }
        let valid = vectors.filter { $0.count == n }
        guard !valid.isEmpty else { return nil }
        var out = [Float](repeating: 0, count: n)
        for v in valid { for i in 0..<n { out[i] += v[i] } }
        let k = Float(valid.count)
        return out.map { $0 / k }
    }
}
