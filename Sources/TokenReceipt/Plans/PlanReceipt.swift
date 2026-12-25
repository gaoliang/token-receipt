import AppKit
import ReceiptCore

extension Pen {
    func planReceipt(
        _ snapshot: UsageSnapshot, _ layout: Layout, _ options: Set<Item>,
        _ tips: inout [Tip], _ label: inout String
    ) {
        guard let source = snapshot.origin, let focus = snapshot.focus else { return }
        let title = snapshot.plan
        header(plan: "PLAN", badge: "AI")
        let date = snapshot.reportedAt ?? snapshot.fetchedAt
        let time = dateText(date, "yyyy/MM/dd HH:mm", snapshot.tz)
        let subtitle =
            source == .file && snapshot.reportedAt == nil
            ? L10n.text("快照导入于 ", "Imported ") + time : source.title + "  ·  " + time
        text(subtitle, 151, 99, 11.5, .medium, .center, 254, ink, true)
        dash(115)
        let x = brand(PlanID(rawValue: snapshot.scope.providerID)?.brand, y: 138, size: 19)
        text(title, x, 138, 19, .heavy, .left, 187 - x)
        let caption =
            snapshot.restricted == true ? L10n.text("已受限", "RESTRICTED") : L10n.text("剩余额度", "QUOTA LEFT")
        text(caption, 278, 138, 11, .bold, .right, 88, ink, true, 0.5)
        text(focus.descriptor?.compactTitle ?? focus.title, 24, 165, 13, .semibold, .left, 138)
        text(snapshot.restricted == true ? "—" : focus.left, 278, 164, 24, .bold, .right, 112, ink, true)
        label = [title, subtitle, caption, focus.title, focus.left].joined(separator: " · ")
        for y in [layout.table - 3, layout.table] { fill(boxRect(24, y, 254, 0.78)) }
        for (index, window) in snapshot.windows.enumerated() {
            let y = layout.table + Double(index) * layout.detail
            var left = 24.0
            for mark in window.modelGroup?.brands ?? [] { left = brand(mark, x: left, y: y + 18, size: 12) }
            text(
                window.descriptor?.compactTitle ?? window.title, left, y + 18, 13, .semibold, .left,
                199 - left)
            text(window.left, 278, y + 18, 14.5, .bold, .right, 76, ink, true)
            let reset = window.resetLabel(in: snapshot.tz)
            let details: String
            allowanceBar(window.fraction.map { 1 - double($0) }, y + 33)
            if let used = window.fraction {
                if let cap = window.limit, cap.unit == .money("USD") {
                    details = L10n.text("上限 ", "Limit ") + money(cap.amount)
                } else {
                    details = L10n.text("已用 ", "Used ") + percent(used)
                }
            } else {
                details = L10n.text("未提供比例", "No percentage")
            }
            text(details, 24, y + 55, 11.3, .medium, .left, 108, ink, true)
            text(reset, 278, y + 55, 11.3, .medium, .right, 145, ink, true)
            let summary = [window.title, window.left, details, reset].joined(separator: " · ")
            tips.append(Tip(box: boxRect(24, y + 4, 254, layout.detail - 8), label: summary))
            label += "\n" + summary
        }
        dash(layout.foot)
        let note = L10n.text("重置时间", "Reset times") + " · " + snapshot.zoneID
        text(note, 24, layout.foot + 18, 11.5, .medium, .left, 171, ink, true)
        label += "\n" + note
        if options.contains(.footer) {
            barcode(dateText(date, "yyMMddHHmm", snapshot.tz), layout.foot, false)
            stamp(
                Mark(
                    source == .sample ? L10n.text("样票", "DEMO") : L10n.text("额度", "PLAN"),
                    snapshot.scope.providerID.uppercased(), ""), layout.foot)
        }
    }

    func allowanceBar(_ remaining: Double?, _ y: Double) {
        // A dashed rule distinguishes an unknown denominator from an exhausted allowance.
        guard let remaining else {
            for i in 0..<64 { fill(boxRect(24 + Double(i) * 4, y + 4, 1.5, 1.5), ink, 0.56) }
            return
        }
        // One block per five percentage points, with fractional ink in the last block.
        let blocks = 20
        let pitch = 256.0 / Double(blocks)
        for index in 0..<blocks {
            let start = 24 + Double(index) * pitch
            let fraction = min(1, max(0, remaining * Double(blocks) - Double(index)))
            fill(boxRect(start, y, pitch - 2, 9), ink, 0.14)
            if fraction > 0 { fill(boxRect(start, y, (pitch - 2) * fraction, 9)) }
        }
    }

    func inlineAllowanceBar(
        _ remaining: Double?, x: Double, y: Double, width: Double, segments: Int = 14, height: Double = 7.5
    ) {
        guard let remaining else {
            let count = max(6, Int(width / 4))
            for i in 0..<count { fill(boxRect(x + Double(i) * 4, y + height / 2 - 0.75, 1.4, 1.4), ink, 0.5) }
            return
        }
        let gap = 1.6
        let cellW = max(2, (width - gap * Double(segments - 1)) / Double(segments))
        for index in 0..<segments {
            let start = x + Double(index) * (cellW + gap)
            let fraction = min(1, max(0, remaining * Double(segments) - Double(index)))
            fill(boxRect(start, y, cellW, height), ink, 0.14)
            if fraction > 0 { fill(boxRect(start, y, cellW * fraction, height)) }
        }
    }
}
