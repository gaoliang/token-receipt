import AppKit
import QuartzCore
import ReceiptCore
import Thermal

final class CenteredNotice: CATextLayer {
    override func draw(in context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: floor((bounds.height - fontSize * 1.25) / 2))
        super.draw(in: context)
        context.restoreGState()
    }
}

final class PrinterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if firstResponder is NSTextView, let letter = event.charactersIgnoringModifiers,
            event.modifierFlags.contains(.command)
        {
            let edits = ["a": "selectAll:", "x": "cut:", "c": "copy:", "v": "paste:", "z": "undo:"]
            if let action = edits[letter] {
                return NSApp.sendAction(NSSelectorFromString(action), to: firstResponder, from: nil)
            }
        }
        return (contentView as? Scene)?.shortcut(event) == true || super.performKeyEquivalent(with: event)
    }
}

enum PaperState: Equatable { case empty, feeding, resting, grabbing, bouncing, exporting, flying, torn }

struct Motion {
    let start: Double
    let from: Double
    let to: Double
}

final class FocusButton: NSButton {
    var trigger: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {}

    override func accessibilityPerformPress() -> Bool {
        trigger?()
        return true
    }
}

@MainActor final class Scene: NSView, NSTextFieldDelegate, NSViewToolTipOwner {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    unowned var owner: Machine
    let renderer: Renderer
    let updateButton = UpdateButton()
    var head = Head()
    var state = PaperState.empty
    var grip: Grip?
    var start = 0.0
    var flipMotion: Motion?
    var drawerMotion: Motion?
    var paper: Paper? { renderer.paper }
    var busy: Bool { [.grabbing, .exporting, .flying, .bouncing].contains(state) }
    var reserve: Double { head.drawer > 0 || drawerMotion != nil ? 158 : 0 }
    var logicalHeight: Double { 96 + reserve + (paper.map { max(248, $0.height) } ?? 0) }
    var reduced: Bool { owner.forceReduced || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var timer: Timer?
    var link: NSObject?
    var flight: FlyingSheet?
    var action: Key?
    var paperTap: PaperAction?
    var message = ""
    var bad = false
    var messageID = UUID()
    var tearGuide: TearGuide?
    var blinkStart: Double?
    var dots = 0
    var dotTimer: Timer?
    var afterTear = ""
    let loadingDots = CALayer()
    let notice = CenteredNotice()
    var name = NSTextField()
    var oldName = ""
    var zones = [Int: String]()
    var controls = [Key: FocusButton]()
    var motor = NSSound(data: Sound.feed.wav())
    var rip = NSSound(data: Sound.tear.wav())
    var tickActive: Bool { timer != nil || link != nil }

    init(_ m: Machine, cpu: Bool) {
        owner = m
        renderer = Renderer(cpu: cpu)
        super.init(frame: boxRect(0, 0, 390, 856))
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(renderer.host)
        name.isBordered = false
        name.drawsBackground = false
        name.alignment = .center
        name.textColor = color(0xffbf53)
        name.font = .systemFont(ofSize: 13, weight: .bold)
        name.focusRingType = .none
        name.maximumNumberOfLines = 1
        name.cell?.usesSingleLineMode = true
        name.isHidden = true
        name.delegate = self
        addSubview(name)
        updateButton.target = m
        updateButton.action = #selector(Machine.updateClicked)
        addSubview(updateButton)
        for k in Key.allCases {
            let b = FocusButton(frame: k.hit)
            b.trigger = { [weak self] in self?.owner.key(k) }
            b.isBordered = false
            b.title = ""
            b.setAccessibilityRole(.button)
            b.setAccessibilityElement(true)
            addSubview(b)
            controls[k] = b
        }
        setAccessibilityRole(.group)
        setAccessibilityElement(true)
        motor?.volume = 0.22
        rip?.volume = 0.20
    }
    @available(*, unavailable) required init?(coder: NSCoder) { return nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.clear(dirtyRect)
        let p = Pen(c)
        head.draw(p, Double(window?.backingScaleFactor ?? 2), showFlag: owner.canMeter)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let window else { return }
        renderer.updateScale(window.backingScaleFactor)
        notice.contentsScale = window.backingScaleFactor
        if state == .resting { renderer.draw(rest) }
        needsDisplay = true
    }

    override func resetCursorRects() {
        for k in Key.allCases where enabled(k) { addCursorRect(k.hit, cursor: .pointingHand) }
        if let paper, state == .resting {
            if paper.body.printable || head.main.enabled {
                addCursorRect(
                    boxRect(44, head.slot, 302, paper.height - 3),
                    cursor: paper.body.printable ? .openHand : .pointingHand)
            }
            if let helpRect { addCursorRect(helpRect, cursor: .pointingHand) }
            for tip in paper.tips where tip.action != nil {
                addCursorRect(paper.surface.projected(tip.box, slot: head.slot), cursor: .pointingHand)
            }
        }
        if head.drawer == 158 { addCursorRect(boxRect(71, 66, 248, 22), cursor: .iBeam) }
    }

    func enabled(_ k: Key) -> Bool {
        switch k {
        case .fold, .finish: return head.drawer == 158 && !owner.finishing
        case .display: return owner.running && !owner.finishing
        case .flag: return owner.canMeter && !owner.finishing
        case .main: return head.main.enabled && !owner.finishing
        case .refresh: return !owner.fetching && !owner.finishing
        default: return true
        }
    }

    func keyAt(_ p: CGPoint) -> Key? { Key.allCases.first { enabled($0) && $0.hit.contains(p) } }

    func local(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func rightMouseDown(with e: NSEvent) { owner.openMenu(false) }

    func perform(_ action: PaperAction) {
        switch action {
        case .main: owner.key(.main)
        case .connect(let id): owner.connectOrRecover(id)
        }
    }

    func paperAction(at point: CGPoint) -> PaperAction? {
        guard let paper, state == .resting, paper.surface.contains(point, head.slot) else { return nil }
        for tip in paper.tips {
            if let action = tip.action, paper.surface.projected(tip.box, slot: head.slot).contains(point) {
                return action
            }
        }
        return !paper.body.printable && head.main.enabled ? .main : nil
    }

    override func mouseDown(with e: NSEvent) {
        owner.interact()
        let p = local(e)
        if head.drawer == 158 && boxRect(71, 66, 248, 22).contains(p), !owner.finishing {
            edit()
            return
        }
        commit()
        action = keyAt(p)
        head.pressed = action
        redrawHead()
        guard action == nil, !owner.exporter.busy, drawerMotion == nil else { return }
        if state == .feeding && CACurrentMediaTime() - start >= 1 { settle() }
        guard state == .resting, let paper, paper.surface.contains(p, head.slot) else { return }
        if let tap = paperAction(at: p) {
            paperTap = tap
            return
        }
        guard paper.body.printable else { return }
        clearMessage()
        clearTearGuide()
        clearTips()
        NSCursor.closedHand.set()
        grip = Grip(p, e.timestamp, head.slot, paper.height)
        state = .grabbing
        if owner.prefs.destination != .copy { owner.landing.prefetch(owner.exporter.folder) }
    }

    override func mouseDragged(with e: NSEvent) {
        let p = local(e)
        if let action {
            head.pressed = action.hit.contains(p) ? action : nil
            redrawHead()
            return
        }
        paperTap = nil
        guard state == .grabbing else { return }
        grip?.update(p, e.timestamp)
        if let grip, !reduced { renderer.draw(grip.pose) }
    }

    override func mouseUp(with e: NSEvent) {
        let p = local(e)
        if let k = action {
            action = nil
            head.pressed = nil
            redrawHead()
            if keyAt(p) == k { owner.key(k) }
            return
        }
        if let tap = paperTap {
            paperTap = nil
            guard tap == paperAction(at: p) else { return }
            perform(tap)
            return
        }
        guard state == .grabbing else { return }
        NSCursor.arrow.set()
        grip?.update(p, e.timestamp, release: true)
        guard let g = grip else { return }
        if g.shouldTear {
            exportReceipt(owner.prefs.destination, true)
        } else if g.didDrag {
            bounce()
        } else if helpRect?.contains(p) == true {
            settle()
            owner.help()
        } else {
            // A refresh can arrive between mouseDown and mouseUp. Copy the visible
            // version first and consume the pending snapshot in the export callback.
            settle(applyPending: false)
            exportReceipt(.copy)
        }
    }

    func shortcut(_ e: NSEvent) -> Bool {
        if name.currentEditor() != nil { return false }
        if e.modifierFlags.contains(.command) {
            switch e.charactersIgnoringModifiers {
            case "c": exportReceipt(.copy)
            case ",": owner.key(.settings)
            case "q": NSApp.terminate(nil)
            default: return false
            }
            return true
        }
        return false
    }

    override func keyDown(with e: NSEvent) {
        if shortcut(e) { return }
        switch e.keyCode {
        case 53: owner.hide()
        case 36, 49, 76: if enabled(.main) { owner.key(.main) }
        default: super.keyDown(with: e)
        }
    }

    func edit() {
        oldName = head.dial?.name ?? ""
        name.stringValue = oldName
        head.editing = true
        name.isHidden = false
        redrawHead()
        window?.makeKey()
        window?.makeFirstResponder(name)
    }

    func commit(_ cancel: Bool = false) {
        guard head.editing else { return }
        head.editing = false
        let value =
            cancel
            ? oldName
            : String(
                (name.currentEditor()?.string ?? name.stringValue).trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).prefix(48))
        window?.makeFirstResponder(self)
        name.isHidden = true
        owner.rename(value)
        redrawHead()
    }

    func controlTextDidEndEditing(_ obj: Notification) { commit() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(cancelOperation(_:)) {
            commit(true)
            return true
        }
        if command == #selector(insertNewline(_:)) {
            commit()
            return true
        }
        return false
    }
}
