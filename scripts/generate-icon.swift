import AppKit
import Foundation

// Generate every macOS icon representation from the cursor and close-button artwork.
// Explicit bitmap dimensions avoid depending on the build machine's display scale.
guard CommandLine.arguments.count == 3,
      let source = NSImage(contentsOfFile: CommandLine.arguments[1]) else {
    fatalError("Usage: generate-icon.swift SOURCE.png OUTPUT.iconset")
}
// Fit the visible tile to the macOS icon grid. Source coordinates are in
// AppKit points from the bottom left, including four pixels of edge coverage.
let art = NSRect(x: 101, y: 101, width: 1037, height: 1039)
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(_ pixels: Int, _ filename: String) throws {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                        isPlanar: false, colorSpaceName: .deviceRGB,
                                        bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        fatalError("Cannot create icon bitmap")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let inset = CGFloat(pixels) * 97 / 1024
    let canvas = NSRect(x: 0, y: 0, width: pixels, height: pixels)
    source.draw(in: canvas.insetBy(dx: inset, dy: inset), from: art, operation: .copy, fraction: 1)
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed")
    }
    try png.write(to: output.appendingPathComponent(filename))
}

for size in [16, 32, 128, 256, 512] {
    try render(size, "icon_\(size)x\(size).png")
    try render(size * 2, "icon_\(size)x\(size)@2x.png")
}
