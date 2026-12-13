import Foundation

/// A greyscale image buffer: `pixels.count == width * height`, values 0...255.
public struct GrayImage: Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width > 0 && height > 0 && pixels.count == width * height, "bad GrayImage dimensions")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    @inline(__always) func at(_ x: Int, _ y: Int) -> UInt8 { pixels[y * width + x] }

    /// Box-filter downscale (area average). Good enough for hashing.
    public func resized(width w: Int, height h: Int) -> [Double] {
        var out = [Double](repeating: 0, count: w * h)
        for oy in 0..<h {
            let y0 = oy * height / h, y1 = max(y0 + 1, (oy + 1) * height / h)
            for ox in 0..<w {
                let x0 = ox * width / w, x1 = max(x0 + 1, (ox + 1) * width / w)
                var sum = 0.0
                for y in y0..<y1 { for x in x0..<x1 { sum += Double(at(x, y)) } }
                out[oy * w + ox] = sum / Double((y1 - y0) * (x1 - x0))
            }
        }
        return out
    }
}

public enum PerceptualHash {
    /// 64-bit difference hash: downscale to 9x8, each bit = left pixel brighter than its right neighbour.
    public static func dHash(_ image: GrayImage) -> UInt64 {
        let small = image.resized(width: 9, height: 8)
        var hash: UInt64 = 0
        var bit: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                if small[y * 9 + x] > small[y * 9 + x + 1] { hash |= (1 << bit) }
                bit += 1
            }
        }
        return hash
    }

    @inline(__always)
    public static func distance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }
}

public enum ImageMetrics {
    /// Variance of the 4-neighbour Laplacian, mapped to 0...1 with `1 - exp(-v / scale)`.
    /// `scale` is a tuning constant; 300 suits ~512 px thumbnails.
    public static func sharpness(_ image: GrayImage, scale: Double = 300) -> Double {
        guard image.width >= 3, image.height >= 3 else { return 0 }
        var sum = 0.0, sumSq = 0.0, n = 0.0
        for y in 1..<(image.height - 1) {
            for x in 1..<(image.width - 1) {
                let c = 4 * Double(image.at(x, y))
                let l = c - Double(image.at(x - 1, y)) - Double(image.at(x + 1, y))
                    - Double(image.at(x, y - 1)) - Double(image.at(x, y + 1))
                sum += l; sumSq += l * l; n += 1
            }
        }
        let mean = sum / n
        let variance = max(0, sumSq / n - mean * mean)
        return 1 - exp(-variance / scale)
    }

    /// Fraction of pixels at or below `low` or at or above `high`.
    public static func clippedFraction(_ image: GrayImage, low: UInt8 = 2, high: UInt8 = 253) -> Double {
        let clipped = image.pixels.reduce(0) { $0 + (($1 <= low || $1 >= high) ? 1 : 0) }
        return Double(clipped) / Double(image.pixels.count)
    }
}
