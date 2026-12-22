import AppKit
import ReceiptCore

/// Discovery inspects executable locations only. Reading an account always
/// starts with a user action or a previously selected connection.
struct WelcomeReceipt {
    let codexAvailable: Bool
    let agyAvailable: Bool
    static var installed: Self {
        Self(
            codexAvailable: PlanTransport.codexAvailable, agyAvailable: PlanTransport.antigravityClient != nil
        )
    }

    func detail(_ id: PlanID) -> String {
        switch id {
        case .codex:
            return codexAvailable
                ? L10n.text("通过 Codex 接入", "Via Codex")
                : L10n.text("需安装 Codex", "Install Codex")
        case .antigravity:
            return agyAvailable
                ? L10n.text("接入 · 手动刷新", "Connect manually")
                : L10n.text("安装官方 agy", "Set up agy")
        case .vercel: return L10n.text("输入网关密钥", "Use Gateway key")
        }
    }
}

extension Pen {
    func welcomeReceipt(_ info: WelcomeReceipt, _ tips: inout [Tip], _ label: inout String) {
        let accent = 0xb53619
        let step = L10n.text("按「接入」打开设置", "Connect opens settings")
        let title = L10n.text("打印第一张小票", "Your first receipt")
        let note = L10n.text("订阅额度 · 点选接入，可添加多个", "Plan allowances · Click to connect")
        let privacy = L10n.text("在设置中开启会话统计", "Enable session statistics in Settings")
        // The paper's left edge sits at x = 44 in the printer. Point the
        // printed cue at the action key even when the panel scales to fit.
        let target = Double(Key.main.hit.midX) - 44
        group {
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.move(to: pt(target - 45, 41))
            c.addCurve(to: pt(target, 11), control1: pt(target - 23, 42), control2: pt(target - 4, 38))
            c.addLine(to: pt(target - 10, 21))
            c.move(to: pt(target, 11))
            c.addLine(to: pt(target + 6, 24))
            stroke(accent, 2.6)
        }
        smile(24, 19, 40)
        text(step, 76, 39, 14.5, .heavy, .left, 146, accent)
        dash(72)
        text(title, 24, 99, 21, .heavy, .left, 254)
        text(note, 24, 124, 12, .medium, .left, 254)
        label = [title, step, note].joined(separator: "\n")
        var y = 145.0
        for id in PlanID.allCases {
            let detail = info.detail(id)
            let action = id.title + " · " + detail
            dash(y)
            let x = brand(id.brand, y: y + 23, size: 16)
            text(id.title, x, y + 23, 14, .bold, .left, 160 - x)
            text(detail, 261, y + 23, 11.5, .medium, .right, 99)
            symbol("chevron.right", boxRect(269, y + 17, 9, 12), ink)
            tips.append(Tip(box: boxRect(16, y, 270, 46), label: action, action: .connect(id)))
            label += "\n" + action
            y += 46
        }
        dash(y)
        let agents = OverviewSection.agentAndModels
        text(agents, 24, y + 19, 14, .bold, .left, 138)
        let codex = brand(.codex, x: 159, y: y + 19, size: 13)
        text("Codex", codex, y + 19, 11.5, .medium, .left, 40)
        let dsh = brand(.deepseek, x: 220, y: y + 19, size: 13)
        text("dsh", dsh, y + 19, 11.5, .medium, .left, 25)
        symbol("chevron.right", boxRect(269, y + 13, 9, 12), ink)
        text(privacy, 24, y + 40, 11.5, .medium, .left, 254)
        let detail = agents + " · Codex / dsh · " + privacy
        tips.append(Tip(box: boxRect(16, y, 270, 54), label: detail, action: .main))
        label += "\n" + detail
    }
}
