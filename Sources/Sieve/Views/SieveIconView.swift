import SwiftUI
import AppKit

/// Minimal geometric Sieve mark: horizontal lines & quietly filtered dots
public struct SieveMarkView: View {
    public var size: CGFloat = 24
    public var accentColor: Color = SieveTheme.textPrimary
    public var dotAccentColor: Color = SieveTheme.accent

    public init(size: CGFloat = 24, accentColor: Color = SieveTheme.textPrimary, dotAccentColor: Color = SieveTheme.accent) {
        self.size = size
        self.accentColor = accentColor
        self.dotAccentColor = dotAccentColor
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let strokeWidth = max(1.3, w * 0.075)

            func drawLine(yRatio: CGFloat, insetRatio: CGFloat) {
                var path = Path()
                let y = h * yRatio
                let x1 = w * insetRatio
                let x2 = w * (1 - insetRatio)
                path.move(to: CGPoint(x: x1, y: y))
                path.addLine(to: CGPoint(x: x2, y: y))
                context.stroke(path, with: .color(accentColor), style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round))
            }

            func drawDot(xRatio: CGFloat, yRatio: CGFloat, color: Color) {
                let r = max(1.4, w * 0.078)
                let rect = CGRect(x: w * xRatio - r, y: h * yRatio - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }

            drawLine(yRatio: 0.25, insetRatio: 0.12)
            drawLine(yRatio: 0.50, insetRatio: 0.21)
            drawLine(yRatio: 0.75, insetRatio: 0.31)

            drawDot(xRatio: 0.38, yRatio: 0.25, color: dotAccentColor)
            drawDot(xRatio: 0.62, yRatio: 0.50, color: accentColor)
            drawDot(xRatio: 0.50, yRatio: 0.75, color: dotAccentColor)
        }
        .frame(width: size, height: size)
    }
}

public enum MenuBarIconGenerator {
    public static func makeTemplateImage(hasActiveUnlock: Bool = false) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let lineWidth: CGFloat = 1.4

            func strokeLine(y: CGFloat, inset: CGFloat) {
                let path = NSBezierPath()
                path.lineWidth = lineWidth
                path.lineCapStyle = .round
                path.move(to: NSPoint(x: inset, y: y))
                path.line(to: NSPoint(x: rect.width - inset, y: y))
                path.stroke()
            }

            func fillDot(x: CGFloat, y: CGFloat, r: CGFloat) {
                let dotRect = NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                NSBezierPath(ovalIn: dotRect).fill()
            }

            // Inverted minimal sieve lines (flipped: false => y=13 is top)
            strokeLine(y: 13.0, inset: 2.2)
            strokeLine(y: 9.0, inset: 3.9)
            strokeLine(y: 5.0, inset: 5.6)

            fillDot(x: 6.8, y: 13.0, r: 1.5)
            fillDot(x: 11.2, y: 9.0, r: 1.5)
            fillDot(x: 9.0, y: 5.0, r: 1.5)

            if hasActiveUnlock {
                // Tiny indicator dot at top-right when temporary unlock is active
                fillDot(x: 15.8, y: 14.5, r: 1.6)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
