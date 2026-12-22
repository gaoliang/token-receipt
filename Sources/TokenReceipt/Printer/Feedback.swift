import AppKit
import QuartzCore
import ReceiptCore

extension Scene {
    func clearMessage() {
        messageID = UUID()
        message = ""
        notice.removeFromSuperlayer()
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
            guard let id = tip.connect else { continue }
            actions.append(
                NSAccessibilityCustomAction(name: tip.label) { [weak self] in
                    self?.owner.connectOrRecover(id)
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
