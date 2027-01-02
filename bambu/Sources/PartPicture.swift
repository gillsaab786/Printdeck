import CoreGraphics
import Foundation
import ImageIO
import simd
import SwiftUI
import UniformTypeIdentifiers

/// What looking into a model's file told: its size in millimetres, and a picture of it.
public struct PartShape: Sendable {
    public var size: [Double]
    public var picture: Data?

    public init(size: [Double], picture: Data?) {
        self.size = size
        self.picture = picture
    }
}

/// Draws a part from its triangles, in shades of white which the page tints as the filament is.
public enum PartPicture {
    /// - mesh: the slicer's own file: its mark, a version, the two counts, the corners and the triangles.
    /// - Returns: a PNG, or nil for a file of another kind.
    public static func draw(mesh: URL, side: Int = 180) -> Data? {
        guard let data = try? Data(contentsOf: mesh, options: .mappedIfSafe) else { return nil }
        return data.withUnsafeBytes { bytes in
            func number(_ at: Int) -> Int { Int(bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
            let header = markLength + 12
            guard bytes.count >= header, number(markLength) == 1 else { return nil }
            let corners = number(markLength + 4), triangles = number(markLength + 8)
            guard corners > 2, triangles > 0, bytes.count >= header + corners * 12 + triangles * 12 else { return nil }
            func value(_ at: Int) -> Float { bytes.loadUnaligned(fromByteOffset: at, as: Float.self) }
            let points = (0..<corners).map { corner in
                let at = header + corner * 12
                return seen(SIMD3(value(at), value(at + 4), value(at + 8)))
            }
            let first = header + corners * 12
            return draw(points, count: triangles, side: side) { triangle, corner in number(first + triangle * 12 + corner * 4) }
        }
    }

    static let markLength = 4

    /// From the front, a little from the right and from above: right, up, and away from the eye.
    private static func seen(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let turn: Float = -0.6, tilt: Float = 0.62
        let x = cos(turn) * point.x - sin(turn) * point.y
        let y = sin(turn) * point.x + cos(turn) * point.y
        return SIMD3(x, point.z * cos(tilt) + y * sin(tilt), y * cos(tilt) - point.z * sin(tilt))
    }

    private static func draw(_ points: [SIMD3<Float>], count: Int, side: Int, corner: (Int, Int) -> Int) -> Data? {
        var low = points[0], high = points[0]
        for point in points {
            low = simd_min(low, point)
            high = simd_max(high, point)
        }
        // Twice as fine, for smooth edges.
        let fine = side * 2
        let span = max(high.x - low.x, high.y - low.y)
        guard span > 0, span.isFinite else { return nil }
        let scale = Float(fine) * 0.92 / span
        let middle = (low + high) / 2
        let half = Float(fine) / 2
        var depth = [Float](repeating: .infinity, count: fine * fine)
        var light = [Float](repeating: 0, count: fine * fine)
        let lamp = simd_normalize(SIMD3<Float>(-0.45, 0.75, -0.55))
        for triangle in 0..<count {
            let ids = (corner(triangle, 0), corner(triangle, 1), corner(triangle, 2))
            guard ids.0 < points.count, ids.1 < points.count, ids.2 < points.count else { return nil }
            func place(_ id: Int) -> SIMD3<Float> {
                let point = (points[id] - middle) * scale
                return SIMD3(half + point.x, half - point.y, point.z)
            }
            let a = place(ids.0), b = place(ids.1), c = place(ids.2)
            let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            guard abs(area) > 1e-6 else { continue }
            var normal = simd_cross(points[ids.1] - points[ids.0], points[ids.2] - points[ids.0])
            let length = simd_length(normal)
            guard length > 0 else { continue }
            normal /= normal.z > 0 ? -length : length
            let shade = 0.34 + 0.66 * max(0, simd_dot(normal, lamp))
            let left = max(0, Int(min(a.x, b.x, c.x))), right = min(fine - 1, Int(max(a.x, b.x, c.x)) + 1)
            let top = max(0, Int(min(a.y, b.y, c.y))), bottom = min(fine - 1, Int(max(a.y, b.y, c.y)) + 1)
            guard left <= right, top <= bottom else { continue }
            for y in top...bottom {
                for x in left...right {
                    let px = Float(x) + 0.5, py = Float(y) + 0.5
                    let u = ((b.x - px) * (c.y - py) - (b.y - py) * (c.x - px)) / area
                    let v = ((c.x - px) * (a.y - py) - (c.y - py) * (a.x - px)) / area
                    let w = 1 - u - v
                    guard u >= 0, v >= 0, w >= 0 else { continue }
                    let away = u * a.z + v * b.z + w * c.z
                    let at = y * fine + x
                    if away < depth[at] {
                        depth[at] = away
                        light[at] = shade
                    }
                }
            }
        }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                var sum: Float = 0, covered: Float = 0
                for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    let at = (y * 2 + dy) * fine + x * 2 + dx
                    if depth[at] < .infinity {
                        sum += light[at]
                        covered += 1
                    }
                }
                // With its cover already in the colour, as the format below says.
                let grey = UInt8(min(255, sum / 4 * 255)), at = (y * side + x) * 4
                pixels[at] = grey
                pixels[at + 1] = grey
                pixels[at + 2] = grey
                pixels[at + 3] = UInt8(covered / 4 * 255)
            }
        }
        return png(pixels, side)
    }

    private static func png(_ pixels: [UInt8], _ side: Int) -> Data? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    private nonisolated(unsafe) static let drawn = NSCache<NSString, CGImage>()

    static func load(_ url: URL) async -> CGImage? {
        let key = url.path(percentEncoded: false) as NSString
        if let image = drawn.object(forKey: key) { return image }
        let image = await Task.detached(priority: .utility) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }.value
        if let image { drawn.setObject(image, forKey: key) }
        return image
    }
}

/// A saved part's picture in the colour of the filament.
struct PartImage: View {
    let model: SavedModel
    let color: Color
    var side: CGFloat = 54
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.22, style: .continuous).fill(.white.opacity(0.06))
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit().colorMultiply(color).padding(side * 0.06).transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                Image(systemName: "cube").foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .task(id: [model.id.uuidString, "\(model.drawn == true)"]) {
            guard model.drawn == true else { return }
            let found = await PartPicture.load(PrintLibrary.picture(model.id))
            withAnimation(.bouncy) { image = found }
        }
    }
}
