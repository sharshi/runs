import CoreImage
import UIKit

/// Glass behind the numbers. iOS's own glass only exists on screen and can't be saved into a picture, so this draws it:
/// the map shows through, bends at the edges, and catches light on the rim. Pieces that sit close together melt into one.
enum Glass {
    private static let ci = CIContext()
    /// All in image units (1080 wide).
    private static let pad = 24.0, bevel = 30.0, bend = 64.0, merge = 14.0, shadow = 16.0

    /// `under` is the picture so far, in output pixels. `k` is output pixels per image unit.
    static func draw(_ g: CGContext, under: CGImage, _ rects: [CGRect], _ s: ImageStyle, k: Double) {
        let w = under.width, h = under.height
        guard !rects.isEmpty, let sharp = pixels(under, w, h), let soft = pixels(blur(under, 3 * k), w, h) else { return }
        let boxes = joined(rects).map { r -> Box in
            let b = r.insetBy(dx: -pad, dy: -pad), hx = b.width / 2, hy = b.height / 2
            return Box(x: b.midX, y: b.midY, hx: hx, hy: hy, r: min(hx, hy, 46))
        }
        let tint = 0.42 * s.textFade, ground = (s.ground.r * 255, s.ground.g * 255, s.ground.b * 255)
        // A dark card has a dimmer rim than a light one.
        let shine = s.ground.luminance > 0.4 ? 1.0 : 0.6

        var out = [UInt8](repeating: 0, count: w * h * 4)
        let all = boxes.dropFirst().reduce(boxes[0].frame) { $0.union($1.frame) }.insetBy(dx: -shadow - 4, dy: -shadow - 4)
        let x0 = max(0, Int(all.minX * k)), x1 = min(w, Int(all.maxX * k) + 1), y0 = max(0, Int(all.minY * k)), y1 = min(h, Int(all.maxY * k) + 1)
        guard x0 < x1, y0 < y1 else { return }
        for py in y0..<y1 {
            let y = (Double(py) + 0.5) / k
            // Only the pieces this row can touch.
            let near = boxes.filter { abs(y - $0.y) < $0.hy + shadow + merge }
            if near.isEmpty { continue }
            for px in x0..<x1 {
                let x = (Double(px) + 0.5) / k, d = distance(x, y, near)
                if d > shadow { continue }
                let i = (py * w + px) * 4
                let cover = min(1, max(0, 0.5 - d * k)), fall = 1 - max(0, d) / shadow, dark = 0.09 * fall * fall * (1 - cover)
                if cover <= 0 { out[i + 3] = UInt8(dark * 255); continue }

                // Which way is out, for bending and for light.
                var nx = distance(x + 0.5, y, near) - distance(x - 0.5, y, near), ny = distance(x, y + 0.5, near) - distance(x, y - 0.5, near)
                let n = max(1e-6, (nx * nx + ny * ny).squareRoot()); nx /= n; ny /= n
                let depth = max(0, -d), t = max(0, 1 - depth / bevel), push = bend * (1 - (1 - t * t).squareRoot())
                // Clear at the rim, where the bend shows, and slightly soft in the middle, where the numbers are.
                let sx = (x - nx * push) * k - 0.5, sy = (y - ny * push) * k - 0.5
                let a = sample(sharp, w, h, sx, sy), b = sample(soft, w, h, sx, sy), clear = min(1, t * 1.6), tint = tint * (1 - 0.65 * clear)
                var c = (b.0 + (a.0 - b.0) * clear, b.1 + (a.1 - b.1) * clear, b.2 + (a.2 - b.2) * clear)
                c.0 += (ground.0 - c.0) * tint; c.1 += (ground.1 - c.1) * tint; c.2 += (ground.2 - c.2) * tint
                // Light from the upper left, with a fainter glint on the far side.
                let facing = -(nx * 0.55 + ny * 0.83), lit = facing > 0 ? facing : -facing * 0.55
                let rim = shine * (exp(-depth / 1.6) * (0.2 + 0.8 * lit) + 0.1 * t * t * lit)
                // The side away from the light is a little darker, so the edge also shows on a white map.
                let shade = 1 - 0.16 * t * t * t * (1 - lit)
                c.0 *= shade; c.1 *= shade; c.2 *= shade
                c.0 += (255 - c.0) * min(1, rim); c.1 += (255 - c.1) * min(1, rim); c.2 += (255 - c.2) * min(1, rim)
                out[i] = UInt8(min(255, max(0, c.0 * cover))); out[i + 1] = UInt8(min(255, max(0, c.1 * cover))); out[i + 2] = UInt8(min(255, max(0, c.2 * cover)))
                out[i + 3] = UInt8(min(1, cover + dark) * 255)
            }
        }
        guard let made = out.withUnsafeMutableBytes({ context($0.baseAddress, w, h)?.makeImage() }) else { return }
        UIImage(cgImage: made).draw(in: CGRect(x: 0, y: 0, width: Double(w) / k, height: Double(h) / k))
    }

    // MARK: Shape

    /// Numbers stacked close together share one straight-sided piece.
    private static func joined(_ rects: [CGRect]) -> [CGRect] {
        var out: [CGRect] = []
        for r in rects.sorted(by: { $0.minY < $1.minY }) {
            if let i = out.firstIndex(where: { min($0.maxX, r.maxX) - max($0.minX, r.minX) > 0.6 * min($0.width, r.width) && r.minY - $0.maxY < 2 * pad + merge }) { out[i] = out[i].union(r) } else { out.append(r) }
        }
        return out
    }

    private struct Box { var x, y, hx, hy, r: Double; var frame: CGRect { CGRect(x: x - hx, y: y - hy, width: 2 * hx, height: 2 * hy) } }

    /// How far a point is outside the glass; negative inside. Nearby pieces blend together smoothly.
    private static func distance(_ x: Double, _ y: Double, _ boxes: [Box]) -> Double {
        var d = Double.infinity
        for b in boxes {
            let qx = abs(x - b.x) - b.hx + b.r, qy = abs(y - b.y) - b.hy + b.r, ox = max(qx, 0), oy = max(qy, 0)
            let one = (ox * ox + oy * oy).squareRoot() + min(max(qx, qy), 0) - b.r
            let mix = max(merge - abs(d - one), 0) / merge
            d = min(d, one) - mix * mix * merge / 4
        }
        return d
    }

    // MARK: Pixels

    private static func blur(_ image: CGImage, _ radius: Double) -> CGImage {
        let input = CIImage(cgImage: image)
        return ci.createCGImage(input.clampedToExtent().applyingGaussianBlur(sigma: radius), from: input.extent) ?? image
    }
    private static func context(_ data: UnsafeMutableRawPointer?, _ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    private static func pixels(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: w * h * 4)
        return out.withUnsafeMutableBytes { raw -> Bool in
            guard let g = context(raw.baseAddress, w, h) else { return false }
            g.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
        } ? out : nil
    }
    private static func sample(_ p: [UInt8], _ w: Int, _ h: Int, _ x: Double, _ y: Double) -> (Double, Double, Double) {
        let x = min(Double(w - 2), max(0, x)), y = min(Double(h - 2), max(0, y)), ix = Int(x), iy = Int(y), fx = x - Double(ix), fy = y - Double(iy)
        let i = (iy * w + ix) * 4, j = i + w * 4
        func at(_ c: Int) -> Double { (Double(p[i + c]) * (1 - fx) + Double(p[i + 4 + c]) * fx) * (1 - fy) + (Double(p[j + c]) * (1 - fx) + Double(p[j + 4 + c]) * fx) * fy }
        return (at(0), at(1), at(2))
    }
}
