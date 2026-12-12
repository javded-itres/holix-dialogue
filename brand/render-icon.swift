import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Holix Dialogue launcher mark. Same instrument as the dialogue stage:
/// void, ice rings, gold orbit, bright core.
let canvas: CGFloat = 1024
let outPath = CommandLine.arguments.dropFirst().first
    ?? "brand/icon-1024.png"

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let cg = CGContext(
    data: nil,
    width: Int(canvas),
    height: Int(canvas),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else {
    fputs("bitmap failed\n", stderr)
    exit(1)
}
cg.translateBy(x: 0, y: canvas)
cg.scaleBy(x: 1, y: -1)
cg.setAllowsAntialiasing(true)
cg.interpolationQuality = .high

func rgba(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xff) / 255,
        green: CGFloat((hex >> 8) & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255,
        alpha: alpha
    )
}

func fillRadial(
    center: CGPoint,
    radius: CGFloat,
    colors: [CGColor],
    locations: [CGFloat]
) {
    let space = CGColorSpaceCreateDeviceRGB()
    guard let gradient = CGGradient(
        colorsSpace: space,
        colors: colors as CFArray,
        locations: locations
    ) else { return }
    cg.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: [.drawsAfterEndLocation]
    )
}

func ring(
    radius: CGFloat,
    width: CGFloat,
    color: CGColor,
    dashes: [CGFloat],
    phase: CGFloat = 0
) {
    cg.saveGState()
    cg.setStrokeColor(color)
    cg.setLineWidth(width)
    cg.setLineCap(.round)
    cg.setLineDash(phase: phase, lengths: dashes)
    let origin = (canvas - radius * 2) / 2
    cg.strokeEllipse(in: CGRect(x: origin, y: origin, width: radius * 2, height: radius * 2))
    cg.restoreGState()
}

let center = CGPoint(x: canvas / 2, y: canvas / 2)

cg.setFillColor(rgba(0x03060c))
cg.fill(CGRect(x: 0, y: 0, width: canvas, height: canvas))

fillRadial(
    center: CGPoint(x: canvas * 0.5, y: canvas * 0.46),
    radius: canvas * 0.58,
    colors: [rgba(0x1c5c78, 0.62), rgba(0x07131c, 0.0)],
    locations: [0, 1]
)

// Stage rings, thickened so they survive a 48 px launcher.
// Outer radius stays inside the Android adaptive safe circle.
ring(radius: 340, width: 26, color: rgba(0x7ef0ff, 0.92), dashes: [86, 40, 16, 46])
ring(radius: 248, width: 18, color: rgba(0xe8c872, 0.95), dashes: [8, 28], phase: 6)
ring(radius: 168, width: 22, color: rgba(0x9ff4ff, 0.82), dashes: [92, 36, 18, 44], phase: 18)

// Ticks sit in the gap between the gold orbit and the outer ice ring.
cg.saveGState()
cg.setStrokeColor(rgba(0xd8fbff, 0.7))
cg.setLineWidth(12)
cg.setLineCap(.round)
let tickInner: CGFloat = 286
let tickOuter: CGFloat = 316
for step in 0..<8 {
    let angle = CGFloat(step) * .pi / 4
    let inner = CGPoint(
        x: center.x + cos(angle) * tickInner,
        y: center.y + sin(angle) * tickInner
    )
    let outer = CGPoint(
        x: center.x + cos(angle) * tickOuter,
        y: center.y + sin(angle) * tickOuter
    )
    cg.move(to: inner)
    cg.addLine(to: outer)
    cg.strokePath()
}
cg.restoreGState()

// Orbit marks. The live stage shows these while a tool runs.
let sats: [(CGFloat, CGFloat, UInt32)] = [
    (-.pi / 2, 14, 0xf4fdff),
    (0.85, 11, 0xe8c872),
    (2.55, 9, 0x7ef0ff),
]
for (angle, radius, hex) in sats {
    let point = CGPoint(
        x: center.x + cos(angle) * 248,
        y: center.y + sin(angle) * 248
    )
    cg.setFillColor(rgba(hex))
    cg.fillEllipse(in: CGRect(
        x: point.x - radius,
        y: point.y - radius,
        width: radius * 2,
        height: radius * 2
    ))
}

fillRadial(
    center: CGPoint(x: center.x, y: center.y - 8),
    radius: 230,
    colors: [
        rgba(0xf4fdff),
        rgba(0x9ff4ff),
        rgba(0x38a8c4, 0.45),
        rgba(0x38a8c4, 0),
    ],
    locations: [0, 0.16, 0.42, 0.72]
)

guard let image = cg.makeImage() else {
    fputs("image failed\n", stderr)
    exit(1)
}
let url = URL(fileURLWithPath: outPath) as CFURL
guard let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else {
    fputs("destination failed\n", stderr)
    exit(1)
}
CGImageDestinationAddImage(dest, image, nil)
if !CGImageDestinationFinalize(dest) {
    fputs("png failed\n", stderr)
    exit(1)
}
