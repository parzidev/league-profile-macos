import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("usage: generate-icon.swift OUTPUT.iconset\n", stderr)
    exit(2)
}

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func makeIcon(size: Int) throws -> Data {
    let dimension = CGFloat(size)
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                        isPlanar: false, colorSpaceName: .deviceRGB,
                                        bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw NSError(domain: "LeagueProfileIcon", code: 1)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }

    let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
    let background = NSBezierPath(roundedRect: rect.insetBy(dx: dimension * 0.035, dy: dimension * 0.035),
                                  xRadius: dimension * 0.22, yRadius: dimension * 0.22)
    let gradient = NSGradient(colors: [NSColor(calibratedRed: 0.13, green: 0.31, blue: 0.31, alpha: 1),
                                       NSColor(calibratedRed: 0.30, green: 0.43, blue: 0.36, alpha: 1)])!
    gradient.draw(in: background, angle: -45)

    let gold = NSColor(calibratedRed: 0.82, green: 0.68, blue: 0.43, alpha: 1)
    let ivory = NSColor(calibratedRed: 0.96, green: 0.93, blue: 0.83, alpha: 1)
    let shield = NSBezierPath()
    shield.move(to: CGPoint(x: dimension * 0.5, y: dimension * 0.83))
    shield.line(to: CGPoint(x: dimension * 0.77, y: dimension * 0.72))
    shield.line(to: CGPoint(x: dimension * 0.74, y: dimension * 0.42))
    shield.curve(to: CGPoint(x: dimension * 0.5, y: dimension * 0.19), controlPoint1: CGPoint(x: dimension * 0.71, y: dimension * 0.29), controlPoint2: CGPoint(x: dimension * 0.59, y: dimension * 0.20))
    shield.curve(to: CGPoint(x: dimension * 0.26, y: dimension * 0.42), controlPoint1: CGPoint(x: dimension * 0.41, y: dimension * 0.20), controlPoint2: CGPoint(x: dimension * 0.29, y: dimension * 0.29))
    shield.line(to: CGPoint(x: dimension * 0.23, y: dimension * 0.72))
    shield.close()
    gold.setStroke()
    shield.lineWidth = dimension * 0.025
    shield.stroke()

    let head = NSBezierPath(ovalIn: CGRect(x: dimension * 0.42, y: dimension * 0.52, width: dimension * 0.16, height: dimension * 0.17))
    ivory.setFill()
    head.fill()
    let shoulders = NSBezierPath()
    shoulders.move(to: CGPoint(x: dimension * 0.34, y: dimension * 0.35))
    shoulders.curve(to: CGPoint(x: dimension * 0.66, y: dimension * 0.35), controlPoint1: CGPoint(x: dimension * 0.34, y: dimension * 0.49), controlPoint2: CGPoint(x: dimension * 0.66, y: dimension * 0.49))
    shoulders.curve(to: CGPoint(x: dimension * 0.34, y: dimension * 0.35), controlPoint1: CGPoint(x: dimension * 0.61, y: dimension * 0.26), controlPoint2: CGPoint(x: dimension * 0.39, y: dimension * 0.26))
    shoulders.close()
    ivory.setFill()
    shoulders.fill()

    context.flushGraphics()
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "LeagueProfileIcon", code: 2)
    }
    return png
}

for (pixels, name) in [(16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
                       (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
                       (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
                       (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
                       (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")] {
    try makeIcon(size: pixels).write(to: output.appendingPathComponent(name))
}
