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
                ? L10n.text("使用现有登录", "Use existing login")
                : L10n.text("需安装客户端", "Install Codex")
        case .antigravity:
            return agyAvailable
                ? L10n.text("手动读取额度", "Read on demand")
                : L10n.text("设置官方 agy", "Set up agy")
        case .vercel: return L10n.text("输入网关密钥", "Use Gateway key")
        }
    }
}

extension Pen {
    func welcomeReceipt(_ info: WelcomeReceipt, _ tips: inout [Tip], _ label: inout String) {
        let accent = 0xb53619
        let step = L10n.text("按「接入」选择来源", "Press Connect to start")
        let title = L10n.text("打印第一张小票", "Your first receipt")
        let note = L10n.text("点选下方任一来源，之后可继续添加", "Click a source below. Add more later.")
        let privacy = L10n.text("只读额度与统计，不读取对话内容", "Usage only. No conversation text.")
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
            text(id.title, 24, y + 23, 14, .bold, .left, 136)
            text(detail, 261, y + 23, 11.5, .medium, .right, 99)
            symbol("chevron.right", boxRect(269, y + 17, 9, 12), ink)
            tips.append(Tip(box: boxRect(16, y, 270, 46), label: action, connect: id))
            label += "\n" + action
            y += 46
        }
        dash(y)
        text(privacy, 151, y + 19, 11, .medium, .center, 254)
        text(L10n.text("齿轮 → 订阅与套餐", "Settings → Plans"), 151, y + 39, 11.5, .bold, .center, 254)
        label += "\n" + privacy
    }
}
