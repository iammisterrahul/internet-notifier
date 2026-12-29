import AppKit

/// A globe with a slash through it. The system's own version needs macOS 14.
func slashedGlobe(pointSize: CGFloat, weight: NSFont.Weight) -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    let globe = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    let image = NSImage(size: globe.size, flipped: false) { rect in
        globe.draw(in: rect)
        let slash = NSBezierPath()
        let inset = rect.width * 0.1
        slash.move(to: NSPoint(x: rect.minX + inset, y: rect.maxY - inset))
        slash.line(to: NSPoint(x: rect.maxX - inset, y: rect.minY + inset))
        slash.lineCapStyle = .round
        // Clear a gap around the slash so it stands out from the globe's lines.
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        slash.lineWidth = pointSize * 0.32
        slash.stroke()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        slash.lineWidth = pointSize * 0.12
        slash.stroke()
        return true
    }
    image.isTemplate = true
    return image
}
