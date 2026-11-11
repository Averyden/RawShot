import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Generates RawShot's 1024x1024 app icon: a horizon split between a smooth
// "processed" sky and a grainy "raw" sky over a single silhouette, with a
// RAW-style aperture blade mark.
//
// Usage: icongen <output.png>

let size = CGFloat(1024)
let args = CommandLine.arguments
guard args.count == 2 else {
    print("usage: icongen <output.png>")
    exit(2)
}

let ctx = CGContext(
    data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8,
    bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

// MARK: - Palette

let processedTop = CGColor(red: 0.42, green: 0.68, blue: 0.96, alpha: 1)
let processedBottom = CGColor(red: 0.62, green: 0.82, blue: 0.99, alpha: 1)
let rawTop = CGColor(red: 0.10, green: 0.24, blue: 0.46, alpha: 1)
let rawBottom = CGColor(red: 0.13, green: 0.34, blue: 0.62, alpha: 1)
let ground = CGColor(red: 0.07, green: 0.09, blue: 0.12, alpha: 1)

// MARK: - Sky

func linearGradient(_ cg: CGContext, top: CGColor, bottom: CGColor, rect: CGRect) {
    let colors = [top, bottom] as CFArray
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
    cg.saveGState()
    cg.clip(to: rect)
    cg.drawLinearGradient(
        gradient, start: CGPoint(x: rect.midX, y: rect.maxY),
        end: CGPoint(x: rect.midX, y: rect.minY), options: []
    )
    cg.restoreGState()
}

// Left half: smooth "processed" sky. Right half: darker "raw" sky.
let full = CGRect(x: 0, y: 0, width: size, height: size)
linearGradient(ctx, top: processedTop, bottom: processedBottom, rect: CGRect(x: 0, y: 0, width: size / 2, height: size))
linearGradient(ctx, top: rawTop, bottom: rawBottom, rect: CGRect(x: size / 2, y: 0, width: size / 2, height: size))

// Grain on the right half only — the "raw" side.
ctx.saveGState()
ctx.clip(to: CGRect(x: size / 2, y: 0, width: size / 2, height: size))
let grainCount = 26000
var seed: UInt64 = 0x9E3779B97F4A7C15
func nextRandom() -> CGFloat {
    seed ^= seed << 13
    seed ^= seed >> 7
    seed ^= seed << 17
    return CGFloat(Double(seed >> 11) / Double(1 << 53))
}
for _ in 0..<grainCount {
    let x = size / 2 + nextRandom() * (size / 2)
    let y = nextRandom() * size
    let alpha = nextRandom() * 0.16
    ctx.setFillColor(CGColor(gray: nextRandom() > 0.5 ? 1 : 0, alpha: alpha))
    let dot = 1 + nextRandom() * 1.8
    ctx.fill(CGRect(x: x, y: y, width: dot, height: dot))
}
ctx.restoreGState()

// MARK: - Horizon and ground

// Horizon line where the two skies meet.
ctx.setFillColor(ground)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size * 0.34))

// Thin divider between the halves so the split reads as intentional.
ctx.setFillColor(CGColor(gray: 1, alpha: 0.5))
ctx.fill(CGRect(x: size / 2 - 1.5, y: 0, width: 3, height: size))

// MARK: - Tree silhouette

func drawTree(_ cg: CGContext, x: CGFloat, baseY: CGFloat, height: CGFloat) {
    let trunkW = height * 0.07
    cg.setFillColor(CGColor(gray: 0, alpha: 0.9))
    // Single-path silhouette: trunk with a rounded canopy cap.
    let path = CGMutablePath()
    let canopyR = height * 0.24
    let canopyY = baseY + height - canopyR
    path.addEllipse(in: CGRect(x: x - canopyR, y: canopyY, width: canopyR * 2, height: canopyR * 2))
    path.addRect(CGRect(x: x - trunkW / 2, y: baseY, width: trunkW, height: height - canopyR * 0.8))
    cg.addPath(path)
    cg.fillPath()
}

// One tree on each side, mirrored heights for balance.
drawTree(ctx, x: size * 0.26, baseY: size * 0.34, height: size * 0.30)
drawTree(ctx, x: size * 0.74, baseY: size * 0.34, height: size * 0.22)

// MARK: - Aperture mark

// A subtle aperture-blade hexagon at top center, ties the icon to "camera".
let center = CGPoint(x: size / 2, y: size * 0.74)
let radius = size * 0.135
let bladePath = CGMutablePath()
var angle = CGFloat.pi / 2
for _ in 0...6 {
    let point = CGPoint(
        x: center.x + cos(angle) * radius,
        y: center.y + sin(angle) * radius
    )
    if angle == .pi / 2 {
        bladePath.move(to: point)
    } else {
        bladePath.addLine(to: point)
    }
    angle += .pi / 3
}
ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
ctx.setLineWidth(size * 0.012)
ctx.addPath(bladePath)
ctx.strokePath()

// Blade lines from hexagon vertices toward center — aperture look.
for i in 0..<6 {
    let a = CGFloat.pi / 2 + CGFloat(i) * .pi / 3
    let outer = CGPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius)
    let inner = CGPoint(x: center.x + cos(a + .pi / 5) * radius * 0.45, y: center.y + sin(a + .pi / 5) * radius * 0.45)
    ctx.move(to: outer)
    ctx.addLine(to: inner)
}
ctx.strokePath()

// MARK: - Export

let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: args[1]) as CFURL, UTType.png.identifier as CFString, 1, nil
)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(args[1])")
