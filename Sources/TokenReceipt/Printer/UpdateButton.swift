import AppKit

/// A real button above the printer keeps update actions out of shared images.
@MainActor final class UpdateButton: NSButton {
    static let height = 40.0
    static let icon: NSImage = {
        let bitmap = Bitmap(18, 18, 3)
        bitmap.draw { p in
            p.fill(boxRect(0, 0, 18, 18), 0xff6b1e, 1, 9)
            p.c.setLineCap(.round)
            p.segment(9, 4, 9, 13, 0x351600, 2)
            p.segment(5, 9, 9, 13, 0x351600, 2)
            p.segment(13, 9, 9, 13, 0x351600, 2)
        }
        return NSImage(cgImage: bitmap.image, size: NSSize(width: 18, height: 18))
    }()

    init() {
        super.init(frame: boxRect(28, -Self.height + 4, 334, 36))
        isBordered = false
        isHidden = true
        setButtonType(.momentaryPushIn)
        setAccessibilityRole(.button)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { return nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let pen = Pen(context)
        let colors = isEnabled ? [0xffc05a, 0xff8b26] : [0xf1efe9, 0xc7c4bb]
        pen.grad(bounds, colors, 10)
        pen.line(bounds.insetBy(dx: 0.5, dy: 0.5), 10, 0x301400, 1, 0.55)
        if isHighlighted { pen.fill(bounds, 0, 0.1, 10) }
        pen.symbol(isEnabled ? "arrow.down.circle.fill" : "clock.fill", boxRect(12, 9, 18, 18), 0x321700)
        pen.text(title, bounds.midX + 8, bounds.midY, 13, .bold, .center, bounds.width - 60, 0x321700)
        if isEnabled { pen.symbol("chevron.right", boxRect(bounds.maxX - 23, 11, 10, 14), 0x321700) }
    }
}
