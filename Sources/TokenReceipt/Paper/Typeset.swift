import AppKit
import CoreImage
import ReceiptCore

extension Pen {
    private var separator: String { L10n.text("，", ", ") }

    func dash(_ y: Double) {
        for i in 0...36 { fill(boxRect(24 + Double(i) * 249.5 / 36, y, 4.5, 1.1)) }
    }

    func header(plan: String? = nil, badge: String = "24h") {
        smile(24, 18, 43)
        text("TOKEN MART", 76, 30, 27, .black, .left, 163, ink, false, 0.3, "HelveticaNeue-CondensedBlack")
        fill(boxRect(246, 19, 32, 23), ink, 1, 4)
        text(badge, 262, 30.5, 14, .bold, .center, 30, 0xffffff, true)
        text(L10n.text("Token 小票", "Token Receipt"), 77, 54, 13.7, .heavy, .left, 96)
        text(plan ?? "DEMO PLAN", 278, 54, 11.5, .bold, .right, 96, ink, true, 1.4)
        if L10n.isEnglish {
            text("Big models. Little receipts.", 151, 77, 11, .semibold, .center, 254, ink, true, 0.6)
        } else {
            text("大模型，开小票。", 24, 77, 11, .semibold, .left, 86)
            text("Big models. Little receipts.", 278, 77, 9.5, .medium, .right, 163, ink, true)
        }
    }

    func tool(_ t: Tool, _ y: Double, _ icons: Bool, _ taxi: Bool, _ tips: inout [Tip]) {
        if let name = t.symbol { symbol(name, boxRect(24, y - 7, 14, 14), ink) }
        let x = icons ? 43.0 : 24.0
        let name = sanitized(t.name)
        let a = money(t.day, taxi)
        let b = money(t.month, false)
        let width = taxi ? 139.0 : max(54, 184 - x - 7 - min(60, Double(a.count) * 8.6))
        text(
            name, x, y, name.count > 10 ? 13 : 14, name.count > 10 ? .semibold : .medium, .left,
            min(111, width), ink, true, overflow: .truncateTail)
        price(t.day, taxi ? 278 : 184, y, 14, taxi ? 88 : 60, .medium, taxi)
        if !taxi { price(t.month, 278, y, 14, 86, .medium, false) }
        let values = taxi ? "  " + a : L10n.text("  今日 ", "  Today ") + a + L10n.text("  本月 ", "  Month ") + b
        tips.append(Tip(box: boxRect(24, y - 10, 254, 20), label: sanitized(t.name, limit: 512) + values))
    }

    func daily(
        _ s: UsageSnapshot, _ l: Layout, _ o: Set<Item>, _ mark: Mark, _ qr: ReceiptCode?,
        _ tips: inout [Tip],
        _ label: inout String
    ) {
        header()
        let at = dateText(s.at, L10n.text("yyyy/MM/dd  HH:mm", "d MMM yyyy  HH:mm"), s.tz)
        let source = mark.code == "COPY" ? L10n.text("离线存根", "Offline copy") : L10n.text("演示数据", "Demo data")
        label = source + " " + at
        text(source + "  ·  " + at, 151, 99, 11.5, .medium, .center, 254, 0x383830, true)
        dash(115)
        if o.contains(.tools), s.nonMonetarySummary == nil {
            text(L10n.text("工具 / USD", "Tool / USD"), 24, 131, 11.5, .semibold, .left, 120, 0x383830, true)
            text(L10n.text("今日", "Today"), 184, 131, 11.5, .semibold, .right)
            text(L10n.text("本月", "This month"), 278, 131, 11.5, .semibold, .right)
            let rows = s.rows
            let icons = rows.contains { $0.symbol != nil }
            if rows.isEmpty {
                let message =
                    s.tools == nil
                    ? L10n.text("工具明细暂不可用", "Tool details unavailable")
                    : L10n.text("本月还没开张", "No usage this month")
                text(message, 24, 155, 13)
                label += separator + message
            }
            for (i, row) in rows.enumerated() {
                tool(row, 155 + 21 * Double(i), icons, false, &tips)
                if let tip = tips.last { label += separator + tip.label }
            }
            if l.mid > l.table {
                for y in [l.table - 3, l.table] { fill(boxRect(24, y, 254, 0.78)) }
            } else {
                dash(l.table)
            }
        }
        let r = l.rows
        if let y = r[.day] {
            let title = L10n.text("今日合计", "Today")
            text(title, 24, y, 16, .bold, .left, 95, ink, false, 0.8)
            price(s.day, 278, y, 25, 156, .bold)
            label += separator + title + " " + money(s.day)
        }
        if let y = r[.month] {
            let big = r[.day] == nil
            let title = L10n.text("本月累计", "This month")
            text(title, 24, y, big ? 16 : 13, .bold, .left, 96, ink, false, 0.8)
            price(s.month, 278, y, big ? 23 : 16, 156, .semibold)
            label += separator + title + " " + money(s.month)
        }
        if let y = r[.extra] {
            text(L10n.text("含加量包", "Add-ons"), 24, y, 11.5)
            if r[.day] != nil {
                text(
                    L10n.text("今日 ", "Today ") + money(s.extraDay), 174, y, 11.5, .medium, .right, 87, ink,
                    true)
                label += separator + L10n.text("今日加量 ", "Add-ons today ") + money(s.extraDay)
            }
            if r[.month] != nil {
                text(
                    L10n.text("本月 ", "Month ") + money(s.extraMonth), 278, y, 11.5, .medium, .right, 99, ink,
                    true)
                label += separator + L10n.text("本月加量 ", "Add-ons this month ") + money(s.extraMonth)
            }
        }
        if let y = r[.balance], let summary = s.nonMonetarySummary {
            text(summary, 24, y, 13, .semibold, .left, 254)
            tips.append(Tip(box: boxRect(24, y - 10, 254, 20), label: summary))
            label += separator + summary
        } else if let y = r[.balance] {
            let title = L10n.text("可用余额", "Available")
            text(title, 24, y, 13, .semibold, .left, 96, ink, false, 0.7)
            price(s.balance, 278, y, 16, 160, .semibold)
            let a = L10n.text("套餐余 ", "Plan left ") + money(s.availablePlan)
            let b = L10n.text("加量包余 ", "Add-ons left ") + money(s.extraLeft)
            if l.detail > 0 {
                text(a, 24, l.detail, 11.5, .medium, .left, 124, ink, true)
                text(b, 278, l.detail, 11.5, .medium, .right, 124, ink, true)
            }
            tips.append(Tip(box: boxRect(24, y - 10, 254, l.detail > 0 ? 45 : 20), label: a + "  ·  " + b))
            label += separator + title + " " + money(s.balance)
        }
        if let y = r[.activity] {
            let completed = s.completed.map(String.init) ?? "—"
            let count = L10n.text("会话完成 " + completed + " 次", "Sessions " + completed)
            text(L10n.text("今日用量", "Today"), 24, y, 11.5, .semibold)
            text(
                countText(s.tokens) + L10n.text(" Token", " tokens"), 179, y, 12, .semibold, .right, 101, ink,
                true)
            text(count, 278, y, 11.5, .medium, .right, 94, ink, true)
            let detail = (s.tokens.map(String.init) ?? "—") + L10n.text(" Token · ", " tokens · ") + count
            tips.append(Tip(box: boxRect(24, y - 10, 254, 20), label: detail))
            label += separator + detail
        }
        let m = l.mid
        if m > l.table { dash(m) }
        let reset =
            s.period?.resetsAt.map {
                let date = dateText($0, L10n.text("MM/dd HH:mm", "d MMM HH:mm"), s.tz)
                return L10n.text(date + " 重置", "Reset " + date)
            } ?? L10n.text("重置时间未知", "Reset unknown")
        if o.contains(.progress) {
            for (y, title, f) in [
                (m + 19, L10n.text("时间进度", "Elapsed"), s.time),
                (m + 39, L10n.text("套餐已用", "Used"), s.usage),
            ] {
                text(title, 24, y, 12, .semibold)
                for j in 0..<27 {
                    let x = 82 + 5.25 * Double(j)
                    fill(boxRect(x, y - 5, 4, 10), ink, 0.15)
                    if let f { fill(boxRect(x, y - 5, 4 * min(1, max(0, 27 * double(f) - Double(j))), 10)) }
                }
                let value = (s.period?.estimated == true && f != nil ? "≈" : "") + percent(f)
                text(value, 278, y, 12.5, .bold, .right, 53, ink, true)
                label += separator + title + " " + value
            }
            text(s.comparison, 24, m + 61, 10.5, .medium, .left, 136)
            if o.contains(.balance) { text(reset, 278, m + 61, 10.5, .medium, .right, 117, ink, true) }
        } else if o.contains(.balance) {
            text(L10n.text("套餐已用 ", "Plan used ") + percent(s.usage), 24, m + 16, 11.5, .semibold, .left, 118)
            text(reset, 278, m + 16, 10.5, .medium, .right, 120, ink, true)
        }
        if l.graphs > m {
            dash(l.graphs)
            let range = [s.period?.start, s.period?.end].compactMap { $0 }.map {
                dateText($0, "yyyy/MM/dd HH:mm", s.tz)
            }.joined(separator: " → ")
            tips.append(
                Tip(
                    box: boxRect(24, m + 1, 254, l.graphs - m - 2),
                    label: range + L10n.text(" · 套餐额度 ", " · Plan limit ") + money(s.quota)
                ))
        }
        for (key, buckets) in [(Item.hours, s.hours), (.days, s.days), (.months, s.months)] {
            if let y = r[key] { chart(key, y, buckets, s, &tips) }
        }
        let f = l.foot
        if f > l.graphs { dash(f) }
        if o.contains(.footer) {
            text("*  " + mark.line + "  *", 151, f + 17, 12.2, .semibold, .center, 250, ink, false, 1.1)
            let code = dateText(s.at, "yyMMddHHmm", s.tz)
            let printed = qr.map { printCode($0, f) } ?? false
            barcode(code, f, printed)
            if printed, let qr {
                tips.append(Tip(box: boxRect(27, f + 31, 44, 44), label: qr.caption, opensHelp: qr.opensHelp))
            }
            stamp(mark, f)
            tips.append(Tip(box: boxRect(201, f + 25, 74, 65), label: mark.reason))
            label += separator + mark.line + separator + mark.stamp
        }
        text(
            L10n.text("DEMO  ·  仅供展示", "DEMO  ·  SAMPLE DATA"), 151, l.height - 22, 10.5,
            .semibold, .center, 246, 0x383830, true, 0.3)
    }

    func chart(_ k: Item, _ b: Double, _ data: [Bucket], _ s: UsageSnapshot, _ tips: inout [Tip]) {
        let month = k == .months
        let hour = k == .hours
        let n = data.count
        let title: String
        if month {
            title = n > 1 ? L10n.text("近 \(n) 个月", "Last \(n) months") : L10n.text("每月用量", "Monthly usage")
        } else {
            title = hour ? L10n.text("今天 · 每小时", "Today · Hourly") : L10n.text("本月 · 每天", "Month · Daily")
        }
        let ty = b + (month ? 10 : 15)
        let top = b + (month ? 19 : 29)
        let h = month ? 38.0 : (hour ? 27 : 32)
        let base = top + h
        let cal = calendar(s.tz)
        let now = month ? n - 1 : cal.component(hour ? .hour : .day, from: s.at) - (hour ? 0 : 1)
        let maxV = data.compactMap(\.value).max()
        var sub = L10n.text("截至 ", "As of ") + dateText(s.at, "HH:mm", s.tz)
        if let maxV, let i = data.firstIndex(of: .amount(maxV)) {
            let peak =
                hour
                ? String(format: "%02d:00", i) : dateText(s.at, "MM/", s.tz) + String(format: "%02d", i + 1)
            sub =
                maxV == 0
                ? L10n.text("已记录 $0.00", "$0.00 recorded")
                : L10n.text("峰值 ", "Peak ") + peak + "  " + money(maxV)
        }
        text(title, 24, ty, 12, .semibold, .left, 100)
        text(
            month ? L10n.text("USD · 本月至今", "USD · Month to date") : sub, 278, ty, 11,
            .medium, .right, 151, ink, true)
        guard let maxV, n > 0 else {
            let empty =
                month
                ? L10n.text("暂无月度记录", "No monthly data")
                : (hour ? L10n.text("暂无小时记录", "No hourly data") : L10n.text("暂无逐日记录", "No daily data"))
            text(empty, 151, top + h / 2, 11, .medium, .center)
            return
        }
        if !month {
            for y in [top, top + h / 2] {
                for j in 0..<64 { fill(boxRect(24 + 4 * Double(j), y, 1.5, 0.85), ink, 0.3) }
            }
        }
        fill(boxRect(24, base, 254, 0.8), ink, 0.6)
        let dx = 254 / Double(n)
        let w = month ? min(20, dx * 0.66) : dx * 0.66
        for (i, item) in data.enumerated() {
            let x = 24 + (Double(i) + 0.5) * dx
            let when = month ? (cal.date(byAdding: .month, value: i - now, to: s.at) ?? s.at) : s.at
            let tick =
                month
                ? dateText(when, L10n.text("MM月", "MMM"), s.tz)
                : String(format: "%02d", hour ? i : i + 1)
            if month
                || (hour
                    ? [0, 6, 12, 18, 23].contains(i)
                    : (i == 0 || i == n - 1 || ((i + 1) % 5 == 0 && n - 1 - i >= 3)))
            {
                text(
                    tick, max(30, min(272, x)), base + 10, 10.5, .medium, .center, month ? min(40, dx) : 16,
                    ink, true,
                    0, nil, item == .future ? 0.48 : 1)
            }
            let date =
                month
                ? dateText(when, "yyyy/MM", s.tz)
                : (hour
                    ? dateText(when, "MM/dd ", s.tz) + tick + ":00" : dateText(when, "yyyy/MM/", s.tz) + tick)
            tips.append(
                Tip(box: boxRect(x - dx / 2, top - 2, dx, h + 18), label: date + " · " + item.summary))
            if let amount = item.value {
                let bar =
                    amount > 0 && maxV > 0 ? max(2.3, (h - (month ? 12 : 0)) * double(amount / maxV)) : 0
                let y = base - bar
                if bar > 0 {
                    fill(boxRect(x - w / 2, y, w, bar), ink, amount == maxV ? 1 : 0.84)
                    if i == now {
                        for j in stride(from: y, to: base, by: 2.4) {
                            fill(boxRect(x - w / 2, j, w, 0.6), 0xffffff, 0.60)
                        }
                    }
                } else if !month {
                    line(boxRect(x - 1.55, base - 6, 3.1, 3.1), 1.55, ink, 0.9)
                }
                if month {
                    text(
                        amount >= 1000
                            ? String(format: "%.1fk", double(amount) / 1000) : money(amount, false), x, y - 7,
                        10.2, .medium, .center, min(40, dx), ink, true)
                }
            } else if item != .future && item != .before {
                fill(boxRect(x - (month ? 4 : 1.9), base - 4, month ? 8 : 3.8, 1))
            }
            if i == now { fill(boxRect(x - w / 2 - 1, base, w + 2, 1.5)) }
        }
    }

    func taxi(_ t: Trip, _ l: Layout, _ o: Set<Item>, _ tips: inout [Tip], _ label: inout String) {
        for x in [24.0, 215] {
            for i in 0..<14 { fill(boxRect(x + 4.5 * Double(i), 20 + 4.5 * Double(i % 2), 4.5, 4.5)) }
        }
        text("TOKEN TAXI", 151, 24.5, 14, .bold, .center, 118, ink, true, 1.9)
        smile(24, 37, 14)
        text(
            t.planChanges == nil ? "Demo Plan" : L10n.text("订阅打表", "Plan meter"), 42, 44, 11.5, .medium,
            .left, 85, ink, true)
        let date = dateText(t.end, L10n.text("yyyy/MM/dd", "d MMM yyyy"), t.tz)
        let region = t.tz == zone ? L10n.text("北京时间", "UTC+8") : t.zoneID
        text(date + " " + region, 278, 44, 10.5, .medium, .right, 146, ink, true)
        let name = sanitized(t.name, limit: 48)
        let trip = L10n.text("行程小票", "Trip receipt")
        text(
            name.isEmpty ? trip : name, 151, 71, 21, .heavy, .center, 254, ink, false, 0.6,
            overflow: .truncateTail)
        if !name.isEmpty { tips.append(Tip(box: boxRect(24, 56, 254, 30), label: name)) }
        let fmt = calendar(t.tz).isDate(t.start, inSameDayAs: t.end) ? "HH:mm:ss" : "MM/dd HH:mm"
        let span = dateText(t.start, fmt, t.tz) + " → " + dateText(t.end, fmt, t.tz)
        text(span, 24, 101, 13, .bold, .left, 165, ink, true)
        let duration = elapsed(t.end.timeIntervalSince(t.start))
        text(duration, 278, 101, 14, .bold, .right, 82, ink, true)
        label += separator + trip + " " + name + separator + span + separator + duration
        if let changes = t.planChanges {
            planMeterRows(changes, t.tokens, l.table, &tips, &label)
        } else {
            demoMeterRows(t, l, o, &tips, &label)
        }
        let f = l.foot
        dash(f)
        if o.contains(.footer) {
            let message =
                t.planChanges == nil
                ? L10n.text("＊  师傅，前面需求变了。 ＊", "*  Change of plans, driver!  *")
                : L10n.text("＊  本趟已结束  ＊", "*  Trip complete  *")
            text(message, 151, f + 20, 12.2, .semibold, .center, 250, ink, false, 1.1)
            barcode(dateText(t.end, "yyMMddHHmm", t.tz), f, false)
            move(236, f + 58, -0.14) {
                line(boxRect(-37, -16, 74, 32), 4, 0xb53224, 1.8, 0.85)
                line(boxRect(-34, -13, 68, 26), 2, 0xb53224, 0.85, 0.85)
                text(
                    L10n.text("已到站", "ARRIVED"), 0, 0, L10n.isEnglish ? 12 : 17, .heavy,
                    .center, 61, 0xb53224, false, L10n.isEnglish ? 0.4 : 1.8, nil, 0.85)
                wear(310, 74, 32)
            }
        }
        let notice =
            t.planChanges == nil
            ? L10n.text("按已入账用量计算，含同期任务，账单可能延迟", "Includes concurrent tasks. Billing may lag.")
            : L10n.text("账户读数含同期活动，额度更新可能延迟", "Account-wide readings may lag.")
        text(notice, 151, l.height - 21, 10.5, .medium, .center, 249, 0x383830)
        label += separator + notice
    }

    private func planMeterRows(
        _ changes: [PlanChange], _ tokens: Int64?, _ top: Double, _ tips: inout [Tip], _ label: inout String
    ) {
        if let tokens {
            let title = L10n.text("Codex 账户增量", "Codex account change")
            text(title, 24, 124, 12, .bold, .left, 142)
            text("+" + countText(tokens) + " tokens", 278, 124, 13, .bold, .right, 111, ink, true)
            let detail = title + " +" + String(tokens) + " tokens"
            tips.append(Tip(box: boxRect(24, 112, 254, 24), label: detail))
            label += separator + detail
        }
        dash(top)
        for (index, change) in changes.enumerated() {
            let y = top + Double(index) * 50
            let title = change.plan.title
            var window = change.modelWindow?.compactTitle ?? ""
            let value: String
            switch change.reading {
            case .remaining(let start, let end):
                if change.modelWindow == nil { window = start.title + L10n.text(" · 剩余", " · Left") }
                value = start.left + " → " + end.left
            case .changedWindow:
                value = L10n.text("额度窗口已变化，无法比较", "Allowance window changed")
            case .missingStart:
                value = L10n.text("未读取到起始额度", "Starting reading unavailable")
            case .missingEnd:
                value = L10n.text("未读取到结束额度", "Ending reading unavailable")
            }
            let x = brand(change.plan.brand, y: y + 15, size: 14)
            text(title, x, y + 15, 13.5, .bold, .left, 151 - x)
            text(
                window, 278, y + 15, 11, .medium, .right, 122, ink, false, 0, nil, 1, overflow: .truncateTail)
            text(value, 24, y + 35, 14.5, .semibold, .left, 254, ink, true)
            let detail = [title, window, value].filter { !$0.isEmpty }.joined(separator: " · ")
            tips.append(Tip(box: boxRect(24, y, 254, 50), label: detail))
            label += separator + detail
        }
    }

    private func demoMeterRows(
        _ t: Trip, _ l: Layout, _ o: Set<Item>, _ tips: inout [Tip], _ label: inout String
    ) {
        if o.contains(.activity) {
            let completed = t.completed.map(String.init) ?? "—"
            let sessions = L10n.text("完成 " + completed + " 次", "Sessions " + completed)
            text(
                countText(t.tokens) + L10n.text(" Token", " tokens"), 24, 124, 13, .bold, .left, 135, ink,
                true)
            text(sessions, 278, 124, 13, .bold, .right, 113, ink, true)
            let detail = (t.tokens.map(String.init) ?? "—") + L10n.text(" Token · ", " tokens · ") + sessions
            tips.append(Tip(box: boxRect(24, 112, 254, 24), label: detail))
            label += separator + detail
        }
        dash(l.table)
        if l.detail > 0 {
            let rows = t.tools ?? []
            let icons = rows.contains { $0.symbol != nil }
            if rows.isEmpty {
                let empty = L10n.text("分项暂不可用", "Breakdown unavailable")
                text(empty, 24, l.table + 16, 13)
                label += separator + empty
            }
            for (i, row) in rows.enumerated() {
                tool(row, l.table + 16 + 20 * Double(i), icons, true, &tips)
                if let tip = tips.last { label += separator + tip.label }
            }
            dash(l.table + l.detail)
        }
        let total = L10n.text("时段用量", "Trip total")
        text(total, 24, l.mid, 16, .bold, .left, 86)
        price(t.total, 278, l.mid, 26, 166, .bold)
        label += separator + total + " " + money(t.total)
        if let note = t.reason ?? (o.contains(.activity) ? t.countReason : nil) {
            text(note, 151, l.mid + 24, 11, .medium, .center, 254)
            label += separator + note
        }
    }
}

struct ReceiptCode {
    let payload: String
    let caption: String
    let opensHelp: Bool

    init?(_ snapshot: UsageSnapshot, proof: Bool, help: URL?) {
        if proof {
            opensHelp = false
            payload = "TOKEN-RECEIPT-DEMO:" + dateText(snapshot.at, "yyMMddHHmm", snapshot.tz)
            caption = L10n.text("演示样码", "Sample code")
        } else if let help, help.scheme == "https", help.host != nil, help.user == nil,
            help.password == nil, help.query == nil, help.fragment == nil
        {
            payload = help.absoluteString
            opensHelp = true
            caption = L10n.text("扫码看同款", "Scan for app")
        } else {
            return nil
        }
    }
}

extension Pen {
    func printCode(_ code: ReceiptCode, _ f: Double) -> Bool {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return false }
        filter.setValue(Data(code.payload.utf8), forKey: "inputMessage")
        filter.setValue("L", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage, output.extent.width <= 43,
            let cg = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(
                output, from: output.extent)
        else { return false }
        let size = cg.width
        let mask = Bitmap(Double(size), Double(size))
        mask.draw { $0.image(cg, boxRect(0, 0, Double(size), Double(size))) }
        let pixels = mask.bytes
        group {
            c.setShouldAntialias(false)
            func edge(_ i: Int) -> Double { (132 * Double(i) / Double(size)).rounded() / 3 }
            for j in 0..<size {
                for i in 0..<size where pixels[(j * size + i) * 4] < 128 {
                    fill(
                        boxRect(27 + edge(i), f + 31 + edge(j), edge(i + 1) - edge(i), edge(j + 1) - edge(j)),
                        0x393933)
                }
            }
        }
        text(code.caption, 49, f + 85, 8.4, .medium, .center, 60, 0x58564e)
        return true
    }

    func barcode(_ s: String, _ f: Double, _ qr: Bool) {
        let patterns = [
            "11221", "21112", "12112", "22111", "11212", "21211", "12211", "11122", "21121", "12121",
        ].map { $0.compactMap(\.wholeNumberValue) }
        let digits = s.compactMap(\.wholeNumberValue)
        guard digits.count == 10 else { return }
        var lengths = [1, 1, 1, 1]
        for k in stride(from: 0, to: 10, by: 2) {
            for j in 0..<5 { lengths += [patterns[digits[k]][j], patterns[digits[k + 1]][j]] }
        }
        lengths += [2, 1, 1]
        move(qr ? 83 : 34, f) {
            if qr { c.scaleBy(x: 0.78, y: 1) }
            var x = 0.0
            for (i, n) in lengths.enumerated() {
                let w = 1.8 * Double(n)
                if i % 2 == 0 { fill(boxRect(x, 42, w, 24)) }
                x += w
            }
            text("*" + s + "*", x / 2, 75, 10.5, .medium, .center, x, ink, true, 2.3)
        }
    }

    func wear(_ n: Int, _ w: Double, _ h: Double) {
        var rng = RandomStream(seed: 41)
        for _ in 0..<n {
            let x = rng.jitter(w / 2)
            let y = rng.jitter(h / 2)
            fill(boxRect(x, y, rng.u() * 1.8, rng.u() * 1.1), 0xfff8ed, 0.62, 0.3)
        }
    }

    func stamp(_ m: Mark, _ f: Double) {
        let red = 0xb53224
        move(237, f + 56, ["02-05", "V 50"].contains(m.code) ? 0.17 : -0.24) {
            c.setAlpha(0.83)
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            let ticket = ["V 50", "100-0", "MINI"].contains(m.code)
            if ticket {
                line(boxRect(-34.5, -23.5, 69, 47), 5, red, 2)
                line(boxRect(-31, -20, 62, 40), 3, red, 0.9)
            } else {
                line(boxRect(-29.5, -29.5, 59, 59), 29.5, red, 2)
                line(boxRect(-26, -26, 52, 52), 26, red, 0.9)
                text(m.code == "02-05" ? "☾" : "★", 0, -17, 10, .heavy, .center, 23, red)
                for y in [-10.0, 9] { segment(-23, y, 23, y, red, 1.2) }
            }
            text(
                m.stamp, 0, ticket ? -5 : 0, m.stamp.count == 2 ? 15.2 : (m.stamp.count == 3 ? 13.5 : 11),
                .heavy, .center, 46, red, false, 1.2)
            text(m.code, 0, ticket ? 10 : 16, 7.5, .heavy, .center, 38, red, true, 1.4)
            wear(500, ticket ? 69 : 60, ticket ? 47 : 60)
            c.endTransparencyLayer()
        }
    }
}
