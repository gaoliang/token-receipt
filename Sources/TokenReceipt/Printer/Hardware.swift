import AppKit
import ReceiptCore

enum Skin: String, Codable, CaseIterable {
    case ivory
    case metal
    case sea

    var title: String {
        switch self {
        case .ivory: return L10n.text(chineseTitle, "Porcelain")
        case .metal: return L10n.text(chineseTitle, "Graphite")
        case .sea: return L10n.text(chineseTitle, "Seafoam")
        }
    }

    var colors: [Int] {
        switch self {
        case .ivory: return [0xFFFEFB, 0xF2F1EC, 0xEAE9E3, 0xE6E4DE, 0xF0EEE8, 0xCCCAC3, 0xA3A098]
        case .metal: return [0x74787E, 0x4D5157, 0x43474D, 0x393C41, 0x46494C, 0x333539, 0x1B1C1E]
        case .sea: return [0xE0FFFB, 0xC6EBE5, 0xB3DCD7, 0xABD4CF, 0xCCECE6, 0x8CB6AF, 0x497D78]
        }
    }

    var chineseTitle: String {
        switch self {
        case .ivory: return "陶瓷白"
        case .metal: return "石墨金属"
        case .sea: return "海盐青"
        }
    }
}

enum PrimaryAction {
    case connect, reprint, back, retry, loading, refresh, settings

    var title: String {
        switch self {
        case .connect: return L10n.text("接入", "Connect")
        case .refresh: return L10n.text("刷新", "Refresh")
        case .settings: return L10n.text("设置", "Settings")
        case .reprint: return L10n.text("补打", "Reprint")
        case .back: return L10n.text("返回", "Back")
        case .retry: return L10n.text("重试", "Retry")
        case .loading: return L10n.text("取单", "Loading")
        }
    }

    var enabled: Bool { self != .loading }
    var symbol: String {
        switch self {
        case .connect: return "plus"
        case .refresh: return "arrow.clockwise"
        case .settings: return "gearshape.fill"
        case .back: return "arrow.uturn.backward"
        default: return "printer.fill"
        }
    }
}

enum Key: CaseIterable {
    case help, refresh, settings, main, flag, display, fold, finish
    var hit: CGRect {
        switch self {
        case .help: return boxRect(176, 16, 35, 37)
        case .refresh: return boxRect(211, 16, 35, 37)
        case .settings: return boxRect(246, 16, 35, 37)
        case .main: return boxRect(281, 16, 68, 37)
        case .flag: return boxRect(351, 13, 39, 57)
        case .display: return boxRect(38, 16, 119, 37)
        case .fold: return boxRect(45, 172, 146, 36)
        case .finish: return boxRect(199, 172, 146, 36)
        }
    }

    var toolbarSymbol: String? {
        switch self {
        case .help: return "questionmark.circle"
        case .refresh: return "arrow.clockwise"
        case .settings: return "gearshape.fill"
        case .main, .flag, .display, .fold, .finish: return nil
        }
    }
}

struct Dial: Equatable {
    var name = ""
    var price = "$0.00"
    var duration = "00:00"
    var tokens = "0"
    var count = "0"
    var status = L10n.text("取数中", "Loading")
    var finishing = false
    var stats = true
    var planLabel: String?
}

struct Head {
    var skin: Skin = .ivory
    var pressed: Key?
    var main = PrimaryAction.reprint
    var led = 0xFFBA3D
    var dim = false
    var flash = 0.0
    var update = false
    var dial: Dial?
    var flip = 0.0
    var drawer = 0.0
    var editing = false
    var slot: Double { 64 + drawer }
    private struct ShellKey: Hashable {
        let skin: Skin
        let scale: Double
    }

    private struct PanelKey: Equatable {
        let skin: Skin
        let dial: Dial
        let editing: Bool
        let pressed: Key?
        let english: Bool
    }

    private static var shells = [ShellKey: CGImage]()
    private static var panel: (key: PanelKey, image: CGImage)?

    func draw(_ p: Pen, _ scale: Double = 2, showFlag: Bool = true) {
        let key = ShellKey(skin: skin, scale: scale)
        if Self.shells[key] == nil {
            let b = Bitmap(390, 99, scale)
            b.draw { q in
                q.shell(skin)
                q.cutter()
                for k in Key.allCases where k.toolbarSymbol != nil { q.key(k, skin, false) }
            }
            Self.shells[key] = b.image
        }
        p.image(Self.shells[key]!, boxRect(0, 0, 390, 99))
        if let k = pressed, k.toolbarSymbol != nil { p.key(k, skin, true) }
        p.key(.main, skin, pressed == .main, main)
        if let dial {
            p.grad(boxRect(38, 16, 119, 37), [0x49443E, 0x120F0C, 0xBBB5A6], 8)
            p.grad(boxRect(40, 18, 115, 32), [0x181510, 0x29221C, 0x191511], 6)
            p.line(boxRect(40, 18, 115, 32), 6, 0, 1.3, 0.8)
            p.glare(boxRect(40, 18, 115, 32), 0.065)
            p.shadow(0, 4, 0.55, 0xff8d15) {
                let state = dial.finishing ? L10n.text("结单中", "Ending") : L10n.text("打表中", "Meter")
                p.text(state, 66, 34, 11.5, .bold, .center, 42, 0xffbe4b)
                p.text(
                    dial.planLabel == nil ? dial.price : dial.duration, 118, 34, 15.5, .heavy, .center, 59,
                    0xffbe4b, true, -0.45)
            }
        } else {
            for dy in [0.8, 0] {
                let v =
                    dy > 0
                    ? (skin == .metal ? 0 : 0xffffff)
                    : (skin == .metal ? 0xF2F1EC : (skin == .sea ? 0x1c3937 : 0x282926))
                p.group {
                    p.c.setAlpha(dy > 0 ? 0.72 : 1)
                    p.smile(42, 21 + dy, 26, v)
                    p.text(
                        L10n.text("Token 小票", "Token Receipt"), 114, 27 + dy,
                        L10n.isEnglish ? 12 : 15, .heavy, .center, 83, v, false, 0.35)
                    p.text(
                        L10n.text("Token Receipt", "USAGE METER"), 114, 42 + dy, 7.9,
                        .bold, .center, 85, v, true)
                }
            }
        }
        p.lamp(led, dim, flash)
        if update {
            p.fill(boxRect(271.5, 19, 6.5, 6.5), 0xff5026, 1, 3.25)
            p.line(boxRect(271.5, 19, 6.5, 6.5), 3.25, 0xffffff)
        }
        if showFlag { p.flag(flip, pressed == .flag) }
        if drawer > 0, let dial {
            let press = pressed == .fold || pressed == .finish ? pressed : nil
            let key = PanelKey(
                skin: skin, dial: dial, editing: editing, pressed: press, english: L10n.isEnglish)
            if Self.panel?.key != key {
                let b = Bitmap(320, 158, 3)
                b.draw { $0.dashboard(dial, skin, editing, press) }
                Self.panel = (key, b.image)
            }
            p.move(0, drawer) {
                p.grad(boxRect(35, 54, 320, 23), skin.colors, 7)
                p.cutter()
            }
            p.group {
                p.c.clip(to: boxRect(35, 55, 320, drawer))
                if let panel = Self.panel { p.image(panel.image, boxRect(35, 55, 320, 158)) }
            }
        }
    }
}

extension Pen {
    func shell(_ s: Skin) {
        let outer = boxRect(28, 9, 334, 68)
        let face = boxRect(29.5, 11, 331, 62)
        shadow(6, 10, 0.36) { fill(boxRect(30, 14, 330, 63), 0x49453c, 1, 15) }
        grad(outer, s.colors, 15.5)
        group {
            c.addPath(path(outer, 15.5))
            c.clip()
            grad(boxRect(28, 66, 334, 11), [0, 0], 0, false, [0, 0.43])
            grad(boxRect(28, 9, 13, 68), [0, 0], 0, true, [0.47, 0])
            grad(boxRect(346, 9, 16, 68), [0, 0], 0, true, [0, 0.53])
            grad(boxRect(28, 9, 334, 4), [0xffffff, 0xffffff], 0, false, [0.8, 0])
        }
        line(outer, 15.5, 0, 0.7, 0.42)
        grad(face, s.colors, 14.5)
        group {
            c.addPath(path(face, 14.5))
            c.clip()
            grad(boxRect(29, 11, 332, 7), [0xffffff, 0xffffff], 0, false, [0.52, 0])
            grad(
                face, [0, 0xffffff, 0xffffff, 0xffffff, 0, 0, 0xffffff, 0], 0, true,
                [0.12, 0.14, 0.02, 0.11, 0.03, 0.01, 0.14, 0.12])
            for x in [29.5, 344.5] {
                grad(
                    boxRect(x, 11, 16, 62), [0, 0xffffff, 0xffffff, 0], 0, true,
                    x < 30 ? [0.28, 0.29, 0.12, 0] : [0, 0.15, 0.33, 0.4])
            }
            if s == .metal {
                var rng = RandomStream(seed: 783)
                for i in 0..<260 {
                    let x = rng.u() * 331 + 10
                    let y = rng.u() * 62 + 11
                    segment(
                        x, y, x + 21 + 156 * rng.u(), y, i % 2 == 0 ? 0xffffff : 0, 0.34,
                        0.02 + 0.045 * rng.u())
                }
            }
            if s == .sea {
                grad(face, [0x005551, 0xffffff, 0xffffff], 0, false, [0.14, 0, 0.2])
                line(boxRect(33, 14, 324, 56), 12, 0x246860, 1.4, 0.63)
                line(boxRect(34, 15, 322, 54), 11, 0xffffff, 1, 0.78)
            }
            speckle(face, s == .metal ? 0.065 : 0.045)
        }
        line(boxRect(30.5, 12, 329, 60), 14, 0xffffff, 0.85, 0.73)
    }

    func cutter() {
        fill(boxRect(34.5, 55.5, 321, 15), 0xffffff, 0.75, 6)
        grad(boxRect(34.5, 54.5, 321, 15), [0x45443E, 0xB7B7AF, 0x5A5954], 6)
        grad(boxRect(35.5, 55.5, 319, 13), [0x191918, 0x53534F, 0x242525, 0x121210, 0x42423F], 5.2)
        fill(boxRect(38, 57.5, 314, 9), 0x0f0f0f, 1, 3.5)
        grad(boxRect(39, 59.5, 312, 5), [0x191916, 0x44433c, 0x292824, 0x10100e], 2)
        fill(boxRect(41, 62, 308, 1), 0xe4decf, 0.23)
    }

    func lamp(_ v: Int, _ dim: Bool, _ flash: Double) {
        grad(boxRect(161, 29, 10, 10), [0x23211c, 0x4c4940, 0xffffff], 5)
        fill(boxRect(162, 30, 8, 8), 0x282624, 1, 4)
        shadow(0, 5, dim ? 0 : 0.88, v) { fill(boxRect(162.75, 30.75, 6.5, 6.5), v, dim ? 0.33 : 1, 3.25) }
        fill(boxRect(164.25, 31.2, 3, 1.7), 0xffffff, 0.92, 0.85)
        if flash > 0 { shadow(0, 7, flash, 0x33fba0) { fill(boxRect(162, 30, 8, 8), 0xb6ffe2, flash, 4) } }
    }

    func key(_ k: Key, _ s: Skin, _ down: Bool, _ action: PrimaryAction? = nil) {
        let orange = k == .main
        let dark = s == .metal
        let x = k.hit.minX + 4
        let w = k.hit.width - 8
        let y = down ? 23.5 : 21
        let base =
            orange
            ? [0xF98046, 0xB63612, 0x8D2E12]
            : (dark ? [0x696C71, 0x36393C, 0x17181B] : [0xE9E9E5, 0xB3B1A9, 0x7D7A72])
        let cap =
            orange
            ? [0xFF965B, 0xFB692E, 0xEF531A]
            : (dark ? [0x7F8389, 0x575C61, 0x4A4C50] : [0xffffff, 0xF5F4EF, 0xE2E1DC])
        let v = orange ? 0x351507 : (dark ? 0xf2f3f3 : 0x4f514f)
        grad(boxRect(x - 1.6, 19.1, w + 3.2, 30.5), [0x4d4a44, 0x8b8880, 0xeae9df], 8.3)
        fill(boxRect(x - 1, 19.8, w + 2, 29.5), 0x211f1b, 0.95, 7.6)
        shadow(0.9, 1.4, 0.64) { grad(boxRect(x, y, w, 47.5 - y), base, 6.9) }
        let r = boxRect(x, y, w, 22.8)
        grad(r, cap, 6.9)
        line(r.insetBy(dx: 0.35, dy: 0.35), 6.55, 0xffffff, 0.75, 0.71)
        let mid = k.hit.midX
        let cy = y + 11.4
        if let action {
            // Leave the full keycap for longer English verbs.
            let hasIcon = !L10n.isEnglish || action == .back || action == .retry
            let x = hasIcon ? mid + 9.5 : mid
            let width = hasIcon ? 30.0 : 52.0
            let size = L10n.isEnglish ? 11.5 : 13.0
            text(action.title, x, cy + 0.7, size, .semibold, .center, width, 0xffba81)
            text(action.title, x, cy, size, .semibold, .center, width, v)
            if hasIcon { symbol(action.symbol, boxRect(mid - 22.5, cy - 6.5, 13, 13), v) }
        } else if let icon = k.toolbarSymbol {
            symbol(icon, boxRect(mid - 7, cy - 7, 14, 14), v)
        }
        if down || action == .loading { fill(r, 0x281209, 0.16, 6.9) }
    }

    func flag(_ flip: Double, _ down: Bool) {
        let theta = flip * 158 * Double.pi / 180
        let project = cos(theta)
        move(376, 41) {
            grad(boxRect(-18, -7.5, 4.5, 15), [0x514d44, 0xffffff, 0x635b4a], 2)
            if abs(project) > 0.09 {
                group {
                    c.scaleBy(x: 1 + 0.045 * sin(theta), y: abs(project) * (down ? 0.87 : 1))
                    let r = boxRect(-11, project > 0 ? -24 : 0, 22, 24)
                    shadow(1.4, 2, 0.42) {
                        grad(
                            r,
                            project > 0
                                ? [0xF19B07, 0xFFCF36, 0xFFC21B, 0xFFB30D, 0xDB7301]
                                : [0x994500, 0xffaf00, 0xffcd29], 5, project > 0)
                    }
                    grad(r, [0xffffdd, 0xffffff, 0x913300], 5, false, [0.41, 0, 0.32])
                    line(r, 5, 0x6e3b07, 0.9)
                    line(r.insetBy(dx: 1, dy: 1), 4.4, 0xfff4ac, 0.85)
                    if project > 0 {
                        c.setLineCap(.round)
                        line(boxRect(-5.5, -16, 11, 11), 5.5, 0x351e06, 1.5)
                        for (a, b, x, y) in [
                            (-1.5, -19.0, 1.5, -19.0), (0, -19, 0, -16), (4, -15, 5, -16), (0, -14, 0, -10.5),
                            (0, -10.5, 2, -9),
                        ] { segment(a, b, x, y, 0x351e06, 1.5) }
                    } else {
                        for y in [14.0, 17] { grad(boxRect(-6.5, y, 13, 2), [0x783700, 0xffdc54], 1) }
                    }
                }
            }
            shadow(1.25, 1.5, 0.5) {
                grad(boxRect(-14, -3.5, 27, 7), [0x3b3023, 0xfffdf5, 0xa99f8d, 0x332b22, 0x958878], 2.3)
            }
            line(boxRect(-14, -3.5, 27, 7), 2.3, 0x30281b, 0.8)
            for x in [-12.5, 9.0] { grad(boxRect(x, -3.5, 2, 7), [0x251e16, 0xffffff, 0x34291e], 0, true) }
        }
    }

    func glare(_ r: CGRect, _ alpha: Double) {
        group {
            c.addPath(path(r, 7))
            c.clip()
            c.move(to: r.origin)
            c.addLine(to: pt(r.minX + 0.70 * r.width, r.minY))
            c.addLine(to: pt(r.minX + 0.25 * r.width, r.maxY))
            c.addLine(to: pt(r.minX, r.maxY))
            c.setFillColor(color(0xfff6ea, alpha).cgColor)
            c.fillPath()
        }
    }

    func dashboard(_ d: Dial, _ s: Skin, _ editing: Bool, _ press: Key?) {
        grad(boxRect(0, 0, 320, 158), s.colors)
        for x in [0.0, 313] { grad(boxRect(x, 0, 7, 158), [0, 0], 0, true, x == 0 ? [0.5, 0] : [0, 0.5]) }
        fill(boxRect(7, 4, 306, 109), 0xffffff, 0.86, 9)
        let g = boxRect(8, 5, 304, 106)
        grad(g, [0x080705, 0x241E1A, 0x171410, 0x211B16], 8)
        glare(g, 0.033)
        for i in stride(from: 10.0, to: 109, by: 2) { fill(boxRect(10, i, 300, 0.5), 0, 0.15) }
        let amber = 0xffbf53
        shadow(0, 5, 0.55, 0xff8912) {
            if !editing {
                let placeholder = L10n.text("点此填写需求名（选填）", "Click to name this trip (optional)")
                text(
                    d.name.isEmpty ? placeholder : d.name, 160, 21, 13, .bold, .center, 248, amber,
                    overflow: .truncateTail)
            }
            text(d.duration, 21, d.stats ? 46 : 56, 23, .bold, .left, 136, amber, true)
            text(d.price, 299, d.stats ? 46 : 56, 23, .heavy, .right, 137, amber, true)
            if let label = d.planLabel {
                text(L10n.text("已用时间", "Elapsed"), 21, 70, 13, .bold, .left, 141, amber, true)
                text(label, 299, 70, 13, .bold, .right, 136, amber, true)
            } else if d.stats {
                text(d.tokens + L10n.text(" Token", " tokens"), 21, 70, 13, .bold, .left, 141, amber, true)
                let count = L10n.text("完成 " + d.count + " 次", "Sessions " + d.count)
                text(count, 299, 70, 13, .bold, .right, 136, amber, true)
            }
        }
        fill(boxRect(21, 82, 278, 0.6), 0xe2be87, 0.44)
        text(d.status, 160, 96, 10.5, .medium, .center, 288, 0xe2be87)
        for k in [Key.fold, .finish] {
            let x = k.hit.minX - 35
            let down = k == press
            let y = down ? 121.0 : 118.8
            fill(boxRect(x, 117, 146, 34), 0x322c25, 1, 7)
            fill(boxRect(x + 1, 120, 144, 30), k == .fold ? 0x938e82 : 0x9f540a, 1, 6)
            let r = boxRect(x + 1, y, 144, 28)
            grad(r, k == .fold ? [0xffffff, 0xf7f6f2, 0xd6d3cd] : [0xffdf82, 0xffc53e, 0xffb010], 6)
            line(r, 6, 0xffffff, 0.7, 0.9)
            let finish = d.finishing ? L10n.text("正在结单…", "Finishing…") : L10n.text("结束打票", "Print trip")
            text(
                k == .fold ? L10n.text("收起", "Collapse") : finish, x + 73, y + 14, 13.5, .bold, .center,
                120, 0x281c0c)
            if down || d.finishing { fill(r, 0, 0.15, 6) }
        }
    }
}
