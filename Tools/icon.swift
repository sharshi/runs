import AppKit

// Draws the app icon: a route shaped like an R, and a border that opens where the route passes, as on the cards.
// Run from the repo root: swiftc Tools/icon.swift -o /tmp/runs-icon && /tmp/runs-icon Runs/Assets.xcassets/AppIcon.appiconset

typealias P = CGPoint
func color(_ h: Int) -> CGColor { CGColor(srgbRed: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: 1) }

let route = CGMutablePath()
route.move(to: P(x: 356, y: 1100)); route.addLine(to: P(x: 356, y: 414))
route.addArc(tangent1End: P(x: 356, y: 296), tangent2End: P(x: 474, y: 296), radius: 118)
route.addLine(to: P(x: 538, y: 296))
route.addArc(center: P(x: 538, y: 422), radius: 126, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
route.addLine(to: P(x: 500, y: 548))
route.addCurve(to: P(x: 760, y: 688), control1: P(x: 572, y: 640), control2: P(x: 650, y: 688)); route.addLine(to: P(x: 1100, y: 688))
let border = CGPath(roundedRect: CGRect(x: 172, y: 172, width: 680, height: 680), cornerWidth: 100, cornerHeight: 100, transform: nil)

/// `ground` is nil for the dark icon, where the system supplies the background.
func draw(_ file: String, ground: Int?, line: Int, frame: Int) {
    let info = ground == nil ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
    let g = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue)!
    g.translateBy(x: 0, y: 1024); g.scaleBy(x: 1, y: -1)
    if let ground { g.setFillColor(color(ground)); g.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024)) }
    g.setLineCap(.butt); g.setLineJoin(.round)
    g.addPath(border); g.setStrokeColor(color(frame)); g.setLineWidth(30); g.strokePath()
    g.setBlendMode(ground == nil ? .clear : .normal)
    g.addPath(route); g.setStrokeColor(color(ground ?? 0)); g.setLineWidth(208); g.strokePath()
    g.setBlendMode(.normal)
    g.addPath(route); g.setStrokeColor(color(line)); g.setLineWidth(102); g.strokePath()
    try! NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appending(path: file))
}
draw("icon.png", ground: 0x0B4F43, line: 0xFFB7CE, frame: 0xFFFFFF)
draw("icon-dark.png", ground: nil, line: 0xFFB7CE, frame: 0xD5E5E1)
draw("icon-tinted.png", ground: 0x000000, line: 0xFFFFFF, frame: 0x9A9A9A)
