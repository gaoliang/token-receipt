import AppKit
import QuartzCore
import ReceiptCore

extension Scene {
    func clearMessage() {
        messageID = UUID()
        message = ""
        notice.removeFromSuperlayer()
        clearTearGuide()
    }

    func showTearGuide() {
        clearTearGuide()
        guard owner.visible, let paper else { return }
        tearGuide = TearGuide(
            parent: owner.panel,
            slot: head.slot,
            paperHeight: paper.height,
            destination: owner.prefs.destination.title
        ) { [weak self] in
            self?.tearGuide = nil
        }
    }

    func clearTearGuide() {
        tearGuide?.dismiss()
        tearGuide = nil
    }

    func toast(_ s: String, _ error: Bool = false) {
        guard owner.visible else { return }
        messageID = UUID()
        let id = messageID
        message = s
        bad = error
        atomicFrame {
            notice.removeFromSuperlayer()
            let font = NSFont.systemFont(ofSize: error ? 13 : 11, weight: .semibold)
            notice.font = font
            notice.fontSize = font.pointSize
            notice.string = s
            notice.contentsScale = window?.backingScaleFactor ?? 2
            notice.truncationMode = .end
            notice.alignmentMode = .center
            notice.foregroundColor = NSColor.white.cgColor
            notice.backgroundColor = color(0x1c1915, 0.88).cgColor
            let measured = (s as NSString).size(withAttributes: [.font: font]).width
            let width = min(331.0, ceil(Double(measured)) + 26)
            notice.frame = boxRect(195 - width / 2, head.slot + 9, width, error ? 31 : 22)
            notice.cornerRadius = 11
            layer?.addSublayer(notice)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (error ? 1.55 : 0.9)) { [weak self] in
            guard let self, self.messageID == id else { return }
            self.clearMessage()
            if self.owner.hasPlan { self.owner.deliverQuotaWarnings() }
        }
    }

    func clearTips() {
        removeAllToolTips()
        zones.removeAll()
        window?.invalidateCursorRects(for: self)
    }

    func addTip(_ r: CGRect, _ title: String) {
        let tag = addToolTip(r, owner: self, userData: nil)
        zones[tag] = title
    }

    func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
        userData: UnsafeMutableRawPointer?
    ) -> String { zones[tag] ?? "" }

    func tips() {
        clearTips()
        name.setAccessibilityLabel(L10n.text("需求名（选填）", "Trip name (optional)"))
        for (k, b) in controls {
            let visible = enabled(k)
            b.isHidden = !visible
            if visible {
                let title = owner.title(k)
                addTip(k.hit, title)
                b.setAccessibilityLabel(title)
            }
        }
        setAccessibilityLabel(paper?.summary ?? L10n.text("Token 小票", "Token Receipt"))
        var actions = [NSAccessibilityCustomAction]()
        for tip in paper?.tips ?? [] {
            guard let action = tip.action else { continue }
            actions.append(
                NSAccessibilityCustomAction(name: tip.label) { [weak self] in
                    self?.perform(action)
                    return true
                })
        }
        if paper?.body.printable == true {
            actions.append(
                NSAccessibilityCustomAction(name: L10n.text("复制小票图片", "Copy receipt image")) {
                    [weak self] in
                    self?.exportReceipt(.copy)
                    return true
                })
        }
        setAccessibilityCustomActions(actions)
        guard state == .resting, drawerMotion == nil, let p = paper else { return }
        for tip in p.tips {
            addTip(p.surface.projected(tip.box, slot: head.slot), tip.label)
        }
    }

    var helpRect: CGRect? {
        guard let paper, let tip = paper.tips.first(where: { $0.opensHelp }) else { return nil }
        return paper.surface.projected(tip.box, slot: head.slot)
    }
}

/// Non-activating side callout shown once on first printable receipt so users
/// discover the pull-to-tear gesture without covering receipt text.
@MainActor final class TearGuide {
    private let panel: NSPanel
    private weak var parentPanel: NSPanel?
    private var dismissItem: DispatchWorkItem?
    private var onDismiss: (() -> Void)?

    init(
        parent: NSPanel,
        slot: Double,
        paperHeight: Double,
        destination: String,
        onDismiss: @escaping () -> Void
    ) {
        self.parentPanel = parent
        self.onDismiss = onDismiss
        let width: CGFloat = 176
        let height: CGFloat = 76
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = parent.level
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false

        let card = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        card.material = .popover
        card.state = .active
        card.wantsLayer = true
        card.layer?.cornerRadius = 11
        card.layer?.masksToBounds = true

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        icon.contentTintColor = color(0xEF531A)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: L10n.text("抓住纸角下拉撕票", "Pull down to tear"))
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false

        let subtitle = NSTextField(
            wrappingLabelWithString: destination + L10n.text(" · 单击复制", " · Click to copy"))
        subtitle.font = .systemFont(ofSize: 10.5)
        subtitle.textColor = .secondaryLabelColor
        subtitle.maximumNumberOfLines = 2
        subtitle.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(icon)
        card.addSubview(title)
        card.addSubview(subtitle)
        panel.contentView = card

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            icon.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),

            title.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
        ])

        let frame = parent.frame
        let area = (parent.screen ?? NSScreen.main)?.visibleFrame ?? frame
        let gap: CGFloat = 10
        let x: CGFloat
        if frame.minX - width - gap >= area.minX {
            x = frame.minX - width - gap
        } else if frame.maxX + gap + width <= area.maxX {
            x = frame.maxX + gap
        } else {
            x = max(area.minX + 8, min(area.maxX - width - 8, frame.minX))
        }
        let targetY = frame.maxY - CGFloat(slot + min(paperHeight * 0.72, max(120, paperHeight - 60)))
        let y = max(area.minY + 12, min(area.maxY - height - 12, targetY))
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        parent.addChildWindow(panel, ordered: .above)
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let callback = self.onDismiss
            self.dismiss()
            callback?()
        }
        dismissItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: work)
    }

    func dismiss() {
        dismissItem?.cancel()
        dismissItem = nil
        onDismiss = nil
        parentPanel?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}
