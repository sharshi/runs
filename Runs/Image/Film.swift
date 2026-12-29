import AVFoundation
import UIKit

/// What every film shares: its size, drawing helpers, and saving it as a video while it's shown.
enum Film {
    static let size = CGSize(width: 1080, height: 1920)
    static let fps = 30.0
    static let full = CGRect(origin: .zero, size: size)
    private static let folder = URL.temporaryDirectory.appending(path: "films")
    /// Removes the last film, for example when what's hidden changes.
    static func removeAll() { try? FileManager.default.removeItem(at: folder) }

    enum Problem: LocalizedError {
        case video(String)
        var errorDescription: String? { switch self { case .video(let why): "Couldn't make the video. \(why)" } }
    }

    /// Draws every picture in order, off the main thread. Plays through `show` no faster than real time, so it can be watched while it's made.
    static func record(_ name: String, frames: Int, show: @escaping @MainActor (CGImage) -> Void, draw: (CGContext, Double) -> Void) async throws -> URL {
        let video = try Video(name: name), began = ContinuousClock.now
        for n in 0..<frames {
            try Task.checkCancellation()
            let t = Double(n) / fps
            let image = try await video.add(n) { g in autoreleasepool { draw(g, t) } }
            let due = began + .seconds(t)
            if ContinuousClock.now < due { try await Task.sleep(until: due, clock: .continuous) }
            await show(image)
        }
        return try await video.finish()
    }

    // MARK: Drawing

    static func context(_ w: Int, _ h: Int, _ data: UnsafeMutableRawPointer? = nil, _ row: Int? = nil) -> CGContext {
        CGContext(data: data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row ?? w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
    }

    static func ease(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }
    static func put(_ g: CGContext, _ image: CGImage?, _ r: CGRect, _ alpha: Double = 1) {
        guard let image, alpha > 0 else { return }
        g.saveGState(); g.setAlpha(alpha); g.translateBy(x: r.minX, y: r.maxY); g.scaleBy(x: 1, y: -1)
        g.draw(image, in: CGRect(origin: .zero, size: r.size)); g.restoreGState()
    }
    static func stroke(_ g: CGContext, _ pieces: [[CGPoint]], _ c: RGBA, _ width: Double, _ alpha: Double) {
        g.setLineCap(.round); g.setLineJoin(.round); g.setLineWidth(width); g.setStrokeColor(c.ui.withAlphaComponent(alpha).cgColor)
        for p in pieces where p.count > 1 { g.addLines(between: p) }
        g.strokePath()
    }
    /// `y` is the baseline. Long lines shrink to fit `room`. With `right`, the text ends at `x`. Returns the width.
    @discardableResult static func text(_ g: CGContext, _ t: String, x: Double, y: Double, _ size: Double, _ weight: UIFont.Weight, _ c: RGBA, _ alpha: Double = 1, right: Bool = false, room: Double? = nil) -> Double {
        guard alpha > 0 else { return 0 }
        func make(_ z: Double) -> NSAttributedString { NSAttributedString(string: t, attributes: [.font: UIFont.systemFont(ofSize: z, weight: weight, width: .condensed), .foregroundColor: c.ui.withAlphaComponent(alpha)]) }
        var s = make(size), z = size
        let room = room ?? (right ? 520 : Self.size.width - x - 84), w = s.size().width
        if w > room { z = size * room / w; s = make(z) }
        UIGraphicsPushContext(g); s.draw(at: CGPoint(x: right ? x - s.size().width : x, y: y - UIFont.systemFont(ofSize: z, weight: weight, width: .condensed).ascender)); UIGraphicsPopContext()
        return s.size().width
    }

    // MARK: Video

    private final class Video {
        private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor

        init(name: String) throws {
            Film.removeAll()
            let folder = Film.folder.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            writer = try AVAssetWriter(outputURL: folder.appending(path: "\(name).mp4"), fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true
            let w = Int(Film.size.width), h = Int(Film.size.height)
            input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000],
                AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
            ])
            input.expectsMediaDataInRealTime = false
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
            ])
            writer.add(input)
            guard writer.startWriting() else { throw problem }
            writer.startSession(atSourceTime: .zero)
        }
        deinit { if writer.status == .writing { writer.cancelWriting() } }

        private var problem: Problem { .video(writer.error?.localizedDescription ?? "The iPhone's video encoder stopped.") }

        /// Draws one picture, adds it to the video and returns it.
        func add(_ n: Int, _ draw: (CGContext) -> Void) async throws -> CGImage {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw problem }
                try await Task.sleep(for: .milliseconds(2))
            }
            var made: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made else { throw problem }
            CVPixelBufferLockBaseAddress(buffer, [])
            let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
            let g = Film.context(w, h, CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetBytesPerRow(buffer))
            g.translateBy(x: 0, y: CGFloat(h)); g.scaleBy(x: 1, y: -1)
            draw(g)
            let image = g.makeImage()
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard let image, adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: CMTimeScale(Film.fps))) else { throw problem }
            return image
        }

        func finish() async throws -> URL {
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw problem }
            return writer.outputURL
        }
    }
}
