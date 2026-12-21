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
        text(title, 24, 138, 19, .heavy, .left, 163)
        let caption =
            snapshot.restricted == true ? L10n.text("已受限", "RESTRICTED") : L10n.text("剩余额度", "QUOTA LEFT")
        text(caption, 278, 138, 11, .bold, .right, 88, ink, true, 0.5)
        text(focus.title, 24, 165, 13, .semibold, .left, 138)
        text(snapshot.restricted == true ? "—" : focus.left, 278, 164, 24, .bold, .right, 112, ink, true)
        label = [title, subtitle, caption, focus.title, focus.left].joined(separator: " · ")
        for y in [layout.table - 3, layout.table] { fill(boxRect(24, y, 254, 0.78)) }
        for (index, window) in snapshot.windows.enumerated() {
            let y = layout.table + Double(index) * layout.detail
            text(window.title, 24, y + 18, 13, .semibold, .left, 175)
            text(window.left, 278, y + 18, 14.5, .bold, .right, 76, ink, true)
            let reset = window.resetLabel(in: snapshot.tz)
            let details: String
            if let used = window.fraction {
                allowanceBar(max(0, 1 - double(used)), y + 33)
                if let cap = window.limit, cap.unit == .money("USD") {
                    details = L10n.text("上限 ", "Limit ") + money(cap.amount)
                } else {
                    details = L10n.text("已用 ", "Used ") + percent(used)
                }
            } else {
                // An unknown denominator is not an empty progress bar.
                for i in 0..<64 { fill(boxRect(24 + Double(i) * 4, y + 37, 1.5, 1.5), ink, 0.56) }
                details = L10n.text("未提供比例", "No percentage")
            }
            text(details, 24, y + 55, 11.3, .medium, .left, 108, ink, true)
            text(reset, 278, y + 55, 11.3, .medium, .right, 145, ink, true)
            let summary = [window.title, window.left, details, reset].joined(separator: " · ")
            tips.append(Tip(box: boxRect(24, y + 4, 254, layout.detail - 8), label: summary))
            label += "\n" + summary
        }
        dash(layout.foot)
        let zone = snapshot.tz.abbreviation(for: snapshot.at) ?? snapshot.zoneID
        let note = L10n.text("重置时间", "Reset times") + " · " + zone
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

    private func allowanceBar(_ remaining: Double, _ y: Double) {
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
}
