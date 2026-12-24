import Cocoa
let output = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let n = CGFloat(pixels)
        let rect = NSRect(x: n * 0.05, y: n * 0.05, width: n * 0.9, height: n * 0.9)
        let background = NSBezierPath(roundedRect: rect, xRadius: n * 0.21, yRadius: n * 0.21)
        let gradient = NSGradient(starting: NSColor(calibratedRed: 0.08, green: 0.76, blue: 0.66, alpha: 1), ending: NSColor(calibratedRed: 0.02, green: 0.36, blue: 0.48, alpha: 1))!
        gradient.draw(in: background, angle: -60)
        let glyph = NSImage(systemSymbolName: "command", accessibilityDescription: "Command key")!
        let symbol = glyph.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: n * 0.6, weight: .medium))!
        // Fit the symbol into the middle 60 % without stretching it.
        let box = n * 0.6
        let aspect = symbol.size.width / symbol.size.height
        let fit = aspect >= 1 ? NSSize(width: box, height: box / aspect) : NSSize(width: box * aspect, height: box)
        let target = NSRect(x: (n - fit.width) / 2, y: (n - fit.height) / 2, width: fit.width, height: fit.height)
        let tinted = NSImage(size: target.size)
        tinted.lockFocus()
        symbol.draw(in: NSRect(origin: .zero, size: target.size))
        NSColor.white.setFill()
        NSRect(origin: .zero, size: target.size).fill(using: .sourceIn)
        tinted.unlockFocus()
        tinted.draw(in: target)
        NSGraphicsContext.restoreGraphicsState()
        let data = bitmap.representation(using: .png, properties: [:])!
        let suffix = scale == 2 ? "@2x" : ""
        try data.write(to: URL(fileURLWithPath: "\(output)/icon_\(size)x\(size)\(suffix).png"))
    }
}
