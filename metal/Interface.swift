import AppKit
import MetalKit

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(calibratedRed: CGFloat((hex >> 16) & 255)/255,
                  green: CGFloat((hex >> 8) & 255)/255,
                  blue: CGFloat(hex & 255)/255, alpha: 1)
    }
}

func text(_ string: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
          color: UInt32 = 0x26383F) -> NSTextField {
    let label = NSTextField(labelWithString: string)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = NSColor(hex: color)
    return label
}

func caption(_ string: String) -> NSTextField {
    let label = text(string, size: 10, weight: .semibold, color: 0x7F8C91)
    label.attributedStringValue = NSAttributedString(string: string, attributes: [
        .kern: 1.5, .font: label.font!, .foregroundColor: label.textColor!
    ])
    return label
}

func column(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
    return stack
}

func studioPanel(_ color: UInt32, radius: CGFloat = 0, border: UInt32? = nil) -> NSView {
    let view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor(hex: color).cgColor
    view.layer?.cornerRadius = radius
    if let border = border {
        view.layer?.borderColor = NSColor(hex: border).cgColor
        view.layer?.borderWidth = 1
    }
    return view
}

final class StudioButton: NSButton {
    var primary = false
    var hint = ""
    override func draw(_ dirtyRect: NSRect) {
        let fill: UInt32 = primary ? (isHighlighted ? 0x326E9E : 0x245A85) : (isHighlighted ? 0x273B4D : 0x192A3B)
        NSColor(hex: fill).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8).fill()
        if !primary {
            NSColor(hex: 0x2C4257).setStroke()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8).stroke()
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor(hex: primary ? 0xF1F7FC : 0xC5D4E2)
        ]
        let size = (title as NSString).size(withAttributes: attributes)
        let x: CGFloat = hint.isEmpty ? (bounds.width-size.width)/2 : 16
        (title as NSString).draw(at: NSPoint(x: x, y: (bounds.height-size.height)/2), withAttributes: attributes)
        if !hint.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .medium),
                .foregroundColor: NSColor(hex: primary ? 0xB3D3EB : 0x788FA5)
            ]
            let size = (hint as NSString).size(withAttributes: attributes)
            (hint as NSString).draw(at: NSPoint(x: bounds.width-size.width-14, y: (bounds.height-size.height)/2),
                                   withAttributes: attributes)
        }
    }
}

final class PlaybackTrack: NSView {
    var fraction: CGFloat = 0 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(hex: 0x1B2B3B).setFill()
        NSBezierPath(roundedRect: bounds,xRadius: 1,yRadius: 1).fill()
        NSColor(hex: 0x497EA7).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0,y: 0,width: bounds.width*fraction,height: bounds.height),xRadius: 1,yRadius: 1).fill()
    }
}

final class FluidCanvas: MTKView {
    var projection = SIMD2<Float>(1,1)
    var pointerChanged: ((SIMD2<Float>?, SIMD2<Float>) -> Void)?
    private var lastPoint: SIMD2<Float>?
    private var lastTime = 0.0
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    private func update(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clip = SIMD2<Float>(Float(point.x/bounds.width)*2-1, Float(point.y/bounds.height)*2-1)
        let world = (clip / projection * 0.5 + SIMD2<Float>(repeating: 0.5)) * SIMD2<Float>(1.6,1)
        let now = ProcessInfo.processInfo.systemUptime
        var velocity = SIMD2<Float>(0,0)
        if let previous = lastPoint {
            velocity = (world-previous) / Float(max(now-lastTime,0.008))
            let magnitude = sqrt(velocity.x*velocity.x+velocity.y*velocity.y)
            if magnitude > 5 { velocity *= 5/magnitude }
        }
        lastPoint = world
        lastTime = now
        pointerChanged?(world,velocity)
    }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); update(event) }
    override func mouseDragged(with event: NSEvent) { update(event) }
    override func mouseUp(with event: NSEvent) { lastPoint = nil; pointerChanged?(nil,.zero) }
}
