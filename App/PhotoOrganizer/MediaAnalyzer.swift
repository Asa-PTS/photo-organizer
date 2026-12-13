import AVFoundation
import CoreGraphics
import Foundation
import Photos
import PhotoOrganizerCore
import Vision

/// Turns a PHAsset into a MediaItem: hashes, Vision feature print, labels and quality signals.
/// All work is on-device; nothing leaves the phone.
struct MediaAnalyzer {
    enum AnalyzerError: Error { case noImage }

    /// Analysis size. ~512 px thumbnails are fast and served quickly from iCloud.
    var targetSize = CGSize(width: 512, height: 512)

    func analyse(_ asset: PHAsset) async throws -> MediaItem {
        var item = MediaItem(
            id: asset.localIdentifier,
            kind: asset.mediaType == .video ? .video : (asset.mediaSubtypes.contains(.photoLive) ? .livePhoto : .photo),
            captureDate: asset.creationDate,
            location: asset.location.map { GeoPoint(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) },
            pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight,
            duration: asset.mediaType == .video ? asset.duration : nil,
            burstID: asset.burstIdentifier,
            isBurstPick: asset.burstSelectionTypes.contains(.userPick),
            isFavorite: asset.isFavorite,
            isEdited: asset.hasAdjustments)

        if asset.mediaType == .video {
            let frames = try await videoFrames(asset)
            guard !frames.isEmpty else { throw AnalyzerError.noImage }
            item.frameHashes = frames.map { PerceptualHash.dHash(Self.gray($0)) }
            item.perceptualHash = item.frameHashes?[frames.count / 2]
            let prints = frames.compactMap { try? Self.featurePrint($0) }
            item.featurePrint = Self.average(prints)
            if let mid = frames.dropFirst(frames.count / 2).first { item.labels = (try? Self.labels(mid)) ?? [:] }
            return item
        }

        let image = try await thumbnail(asset)
        let gray = Self.gray(image)
        item.perceptualHash = PerceptualHash.dHash(gray)
        item.featurePrint = try? Self.featurePrint(image)
        item.labels = (try? Self.labels(image)) ?? [:]
        item.quality.sharpness = ImageMetrics.sharpness(gray)
        item.quality.clippedFraction = ImageMetrics.clippedFraction(gray)
        item.quality.faceQuality = try? Self.faceQuality(image)
        if #available(iOS 18.0, *) {
            if let result = try? await Self.aesthetics(image) {
                item.quality.aesthetics = result.score
                item.quality.isUtility = result.isUtility
            }
        }
        return item
    }

    // MARK: Image loading

    private func thumbnail(_ asset: PHAsset) async throws -> CGImage {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat   // one callback only
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true       // iCloud-only photos
        options.version = .current
        return try await withCheckedThrowingContinuation { cont in
            PHImageManager.default().requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFit,
                                                  options: options) { image, _ in
                if let cg = image?.cgImage { cont.resume(returning: cg) } else { cont.resume(throwing: AnalyzerError.noImage) }
            }
        }
    }

    private func videoFrames(_ asset: PHAsset) async throws -> [CGImage] {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .fastFormat
        let avAsset: AVAsset = try await withCheckedThrowingContinuation { cont in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { av, _, _ in
                if let av { cont.resume(returning: av) } else { cont.resume(throwing: AnalyzerError.noImage) }
            }
        }
        let generator = AVAssetImageGenerator(asset: avAsset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = targetSize
        var frames: [CGImage] = []
        for fraction in [0.1, 0.3, 0.5, 0.7, 0.9] {
            let time = CMTime(seconds: asset.duration * fraction, preferredTimescale: 600)
            if let frame = try? await generator.image(at: time) { frames.append(frame.image) }
        }
        return frames
    }

    // MARK: Vision

    static func featurePrint(_ image: CGImage) throws -> [Float] {
        let request = VNGenerateImageFeaturePrintRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard let obs = request.results?.first, obs.elementType == .float else { return [] }
        return obs.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    static func labels(_ image: CGImage, minConfidence: Float = 0.3) throws -> [String: Float] {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        var out: [String: Float] = [:]
        for obs in request.results ?? [] where obs.confidence >= minConfidence { out[obs.identifier] = obs.confidence }
        return out
    }

    /// Average face capture quality 0...1 (eyes open, sharp, facing camera); nil when there are no faces.
    static func faceQuality(_ image: CGImage) throws -> Double? {
        let request = VNDetectFaceCaptureQualityRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        let q = (request.results ?? []).compactMap(\.faceCaptureQuality)
        return q.isEmpty ? nil : Double(q.reduce(0, +)) / Double(q.count)
    }

    @available(iOS 18.0, *)
    static func aesthetics(_ image: CGImage) async throws -> (score: Double, isUtility: Bool) {
        let obs = try await CalculateImageAestheticsScoresRequest().perform(on: image)
        return ((Double(obs.overallScore) + 1) / 2, obs.isUtility) // overallScore is -1...1
    }

    // MARK: Helpers

    static func gray(_ image: CGImage) -> GrayImage {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        pixels.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return GrayImage(width: w, height: h, pixels: pixels)
    }

    static func average(_ vectors: [[Float]]) -> [Float]? {
        guard let n = vectors.first?.count, n > 0 else { return nil }
        var out = [Float](repeating: 0, count: n)
        for v in vectors where v.count == n { for i in 0..<n { out[i] += v[i] } }
        return out.map { $0 / Float(vectors.count) }
    }
}
