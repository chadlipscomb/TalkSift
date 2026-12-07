// Draws the app icon: a frame of film with a speech bubble in it.
// Usage: swift Tools/make-icon.swift <out.png>   (1024 x 1024)
import AppKit
import CoreGraphics

let side = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: space,
        components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha])!
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// The plate: the rounded square every Mac icon sits on, with the usual margin.
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.28))
ctx.addPath(rounded(plate, 186))
ctx.setFillColor(color(0xF2613C))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(rounded(plate, 186))
ctx.clip()
let gradient = CGGradient(
    colorsSpace: space, colors: [color(0xFFB84D), color(0xF2553C)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(
    gradient, start: CGPoint(x: plate.midX, y: plate.maxY), end: CGPoint(x: plate.midX, y: plate.minY), options: [])
ctx.restoreGState()

// The film: a dark strip with sprocket holes along its top and bottom edges.
let film = CGRect(x: 196, y: 262, width: 632, height: 500)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: color(0x5A1206, 0.35))
ctx.addPath(rounded(film, 58))
ctx.setFillColor(color(0x231C33))
ctx.fillPath()
ctx.restoreGState()

let holes = 6
let hole = CGSize(width: 52, height: 40)
let gap = (film.width - 2 * 44 - CGFloat(holes) * hole.width) / CGFloat(holes - 1)
for row in [film.maxY - 30 - hole.height, film.minY + 30] {
    for i in 0..<holes {
        let x = film.minX + 44 + CGFloat(i) * (hole.width + gap)
        ctx.addPath(rounded(CGRect(x: x, y: row, width: hole.width, height: hole.height), 12))
    }
}
ctx.setFillColor(color(0xFFE2B8))
ctx.fillPath()

// The speech bubble, in the picture area of the frame, with its tail at the
// lower left.
let bubble = CGRect(x: 318, y: 404, width: 388, height: 226)
let path = CGMutablePath()
path.addPath(rounded(bubble, 84))
path.move(to: CGPoint(x: bubble.minX + 70, y: bubble.minY + 16))
path.addLine(to: CGPoint(x: bubble.minX + 34, y: bubble.minY - 56))
path.addLine(to: CGPoint(x: bubble.minX + 168, y: bubble.minY + 6))
path.closeSubpath()
ctx.addPath(path)
ctx.setFillColor(color(0xFFFFFF))
ctx.fillPath()

// Three dots: someone is talking.
for i in 0..<3 {
    let centre = CGPoint(x: bubble.midX + CGFloat(i - 1) * 96, y: bubble.midY)
    ctx.addEllipse(in: CGRect(x: centre.x - 27, y: centre.y - 27, width: 54, height: 54))
}
ctx.setFillColor(color(0xF2613C))
ctx.fillPath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
