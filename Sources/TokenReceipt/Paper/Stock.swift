import AppKit
import ReceiptCore
import Thermal

enum Roll: String, Codable, CaseIterable {
    case warm
    case white

    var title: String {
        switch self {
        case .warm: return L10n.text(chineseTitle, "Warm classic")
        case .white: return L10n.text(chineseTitle, "Bright white")
        }
    }

    var chineseTitle: String {
        switch self {
        case .warm: return "经典暖纸"
        case .white: return "便利店白"
        }
    }
}
private let glyphs: [Character: [Int]] = [
    "0": [
        0x0FC, 0x1FE, 0x387, 0x303, 0x303, 0x303, 0x303, 0x303, 0x303, 0x303, 0x303, 0x303, 0x303, 0x387,
        0x1FE, 0x0FC,
    ],
    "1": [
        0x030, 0x070, 0x0F0, 0x1F0, 0x130, 0x030, 0x030, 0x030, 0x030, 0x030, 0x030, 0x030, 0x030, 0x030,
        0x1FE, 0x1FE,
    ],
    "2": [
        0x0FC, 0x1FE, 0x387, 0x303, 0x003, 0x007, 0x00E, 0x01C, 0x038, 0x070, 0x0E0, 0x1C0, 0x380, 0x300,
        0x3FF, 0x3FF,
    ],
    "3": [
        0x0FC, 0x1FE, 0x387, 0x303, 0x003, 0x007, 0x00E, 0x07C, 0x07E, 0x007, 0x003, 0x003, 0x303, 0x387,
        0x1FE, 0x0FC,
    ],
    "4": [
        0x00C, 0x01C, 0x03C, 0x07C, 0x0EC, 0x0CC, 0x18C, 0x38C, 0x30C, 0x30C, 0x3FF, 0x3FF, 0x00C, 0x00C,
        0x00C, 0x00C,
    ],
    "5": [
        0x3FF, 0x3FF, 0x300, 0x300, 0x300, 0x300, 0x3FC, 0x3FE, 0x007, 0x003, 0x003, 0x003, 0x303, 0x387,
        0x1FE, 0x0FC,
    ],
    "6": [
        0x03C, 0x07C, 0x0E0, 0x1C0, 0x380, 0x300, 0x3FC, 0x3FE, 0x387, 0x303, 0x303, 0x303, 0x303, 0x387,
        0x1FE, 0x0FC,
    ],
    "7": [
        0x3FF, 0x3FF, 0x003, 0x007, 0x00E, 0x00C, 0x01C, 0x018, 0x038, 0x030, 0x070, 0x060, 0x060, 0x060,
        0x060, 0x060,
    ],
    "8": [
        0x0FC, 0x1FE, 0x387, 0x303, 0x303, 0x303, 0x186, 0x0FC, 0x1FE, 0x387, 0x303, 0x303, 0x303, 0x387,
        0x1FE, 0x0FC,
    ],
    "9": [
        0x0FC, 0x1FE, 0x387, 0x303, 0x303, 0x303, 0x303, 0x387, 0x1FF, 0x0FF, 0x003, 0x007, 0x00E, 0x01C,
        0x0F8, 0x0F0,
    ],
    ".": [
        0x000, 0x000, 0x000, 0x000, 0x000, 0x000, 0x000, 0x000, 0x000, 0x000, 0x000, 0x000, 0x000, 0x070,
        0x070, 0x070,
    ],
    "$": [
        0x030, 0x030, 0x0FC, 0x1FE, 0x3B7, 0x333, 0x330, 0x1F0, 0x0FC, 0x03E, 0x033, 0x333, 0x3B7, 0x1FE,
        0x0FC, 0x030, 0x030,
    ],
    "<": [
        0x000, 0x000, 0x003, 0x007, 0x01E, 0x078, 0x1E0, 0x380, 0x380, 0x1E0, 0x078, 0x01E, 0x007, 0x003,
        0x000, 0x000,
    ],
]

extension Pen {
    func price(
        _ value: Decimal?, _ x: Double, _ y: Double, _ size: Double, _ width: Double,
        _ weight: NSFont.Weight = .medium, _ usd: Bool = true
    ) {
        let s = money(value, usd)
        guard white, s.allSatisfy({ glyphs[$0] != nil }) else {
            text(s, x, y, size, weight, .right, width, ink, true, size > 21 ? -0.8 : 0)
            return
        }
        let py = size / 21.5
        let px = min(py, width / (12 * Double(s.count)))
        let bits = CGMutablePath()
        for (i, letter) in s.enumerated() {
            let rows = glyphs[letter]!
            for (j, mask) in rows.enumerated() {
                for col in 0..<10 where mask & (1 << (9 - col)) != 0 {
                    bits.addRect(
                        boxRect(
                            x + Double(12 * (i - s.count) + 1 + col) * px,
                            y + (Double(j) - Double(rows.count) / 2) * py, px, py))
                }
            }
        }
        c.addPath(bits)
        c.setFillColor(color(0x141516).cgColor)
        c.fillPath()
    }

    func stock(_ h: Double) {
        var gen = RandomStream(seed: 71299)
        let edge = CGMutablePath()
        let segments = 2 * Int(cutterTeeth)
        edge.move(to: pt(302, h - 0.5))
        for i in 1...segments {
            let x = 302 * Double(segments - i) / Double(segments)
            let depth = i.isMultiple(of: 2) ? 0.5 : 2.0
            edge.addLine(to: pt(x, h - depth + gen.jitter(0.09)))
        }
        c.addPath(edge)
        c.addLine(to: .zero)
        c.addLine(to: pt(302, 0))
        c.closePath()
        c.clip()
        let r = boxRect(0, 0, 302, h)
        grad(r, [0xEAE6DC, 0xF8F6ED, 0xFEFCF5, 0xF7F5EB, 0xFCFBF3, 0xFCFAF2, 0xF8F6ED, 0xF1EEE3], 0, true)
        if let url = asset("Stock.png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let paper = CGImageSourceCreateImageAtIndex(source, 0, nil)
        {
            group {
                c.setAlpha(0.71)
                c.setBlendMode(.multiply)
                for i in 0..<Int(ceil(h / 811)) {
                    move(0, h - 811 * Double(i)) {
                        if i % 2 == 1 {
                            c.scaleBy(x: 1, y: -1)
                            c.translateBy(x: 0, y: 811)
                        }
                        image(paper, boxRect(0, -811, 302, 811))
                    }
                }
            }
        }
        for (x, y, rot, a) in [
            (2.0, 95.0, -0.51, 0.038), (253, 183, 0.27, 0.041), (220, 311, -0.40, 0.028),
            (18, 411, 0.49, 0.036), (262, 548, -0.44, 0.038),
        ] {
            move(x, y, rot) {
                c.clip(to: boxRect(-65, -38, 130, 76))
                c.scaleBy(x: 4, y: 1)
                for (v, alpha, cy, radius) in [(0x42280e, a, 0.0, 17.0), (0xffffff, 0.26, 9, 6)] {
                    let g = CGGradient(
                        colorsSpace: rgb, colors: [color(v, alpha).cgColor, color(v, 0).cgColor] as CFArray,
                        locations: nil)!
                    c.drawRadialGradient(
                        g, startCenter: pt(0, cy), startRadius: 0, endCenter: pt(0, cy), endRadius: radius,
                        options: [])
                }
            }
        }
        gen.seed = 71299
        for i in 0..<150 {
            let v = i % 2 == 0 ? 0x674827 : 0xffffff
            grad(boxRect(gen.u() * 302, 0, 0.5 + 5 * gen.u(), h), [v, v], 0, true, [0.015 * gen.u(), 0])
        }
        for i in 0..<Int(9500 * h / 811) {
            let x = gen.u() * 302
            let y = gen.u() * h
            segment(
                x, y, x + gen.jitter(1), y + gen.jitter(1), 0x756952, 0.25 + gen.u() * 0.5,
                0.025 + 0.09 * gen.u())
            if i % 17 == 0 { fill(boxRect(x, y, 0.6, 0.6), 0x756952, 0.13) }
        }
        speckle(r, 0.075)
        grad(boxRect(0, h - 38, 302, 38), [0x625741, 0x625741], 0, false, [0, 0.035])
        grad(boxRect(0, h - 8, 302, 8), [0xffffff, 0xffffff], 0, false, [0, 0.22])
        c.clip(to: boxRect(0, h - 9, 302, 9))
        c.setLineJoin(.round)
        c.addPath(edge)
        stroke(0x62472e, 0.55, 0.22)
        c.translateBy(x: 0, y: -0.5)
        c.addPath(edge)
        stroke(0xffffff, 0.45, 0.52)
    }
}
private let rollImage: CGImage = {
    let b = Bitmap(302, 811, 3)
    b.draw { $0.stock(811) }
    return b.image
}()

enum Content {
    case welcome(WelcomeReceipt)
    case overview(PlanOverview)
    case daily(UsageSnapshot, Mark)
    case taxi(Trip)
    case loading
    case error(String)
    var printable: Bool {
        switch self {
        case .welcome, .error, .loading: return false
        case .overview(let overview): return overview.hasReadings
        default: return true
        }
    }
    var taxi: Bool {
        if case .taxi = self { return true }
        return false
    }
}

enum PaperAction: Equatable {
    case main
    case connect(PlanID)
}

struct Tip {
    let box: CGRect
    let label: String
    var opensHelp = false
    var action: PaperAction?
}

struct Surface {
    let height: Double
    let vertices: [Vertex]
    let rows: Int

    init(_ height: Double) {
        var buffer = [Vertex](repeating: Vertex(), count: Int(vertexCount))
        rows = Int(mesh(&buffer, rest, height, 1, 1, 390, 0))
        vertices = buffer
        self.height = height
    }

    func point(_ x: Double, _ y: Double, _ slot: Double) -> CGPoint {
        let count = Int(columns)
        let stride = count + 1
        let a = max(0, min(Double(count), x / 302 * Double(count)))
        let i = min(count - 1, Int(a))
        // The first strip can be shorter than the others. Read its location
        // from the texture coordinates so hit testing follows Thermal's mesh.
        let firstV = Double(vertices[0].v)
        let lastV = Double(vertices[rows * stride].v)
        let v = firstV + (lastV - firstV) * min(1, max(0, y / height))
        var lower = 0
        var upper = rows
        while upper - lower > 1 {
            let mid = (lower + upper) / 2
            if Double(vertices[mid * stride].v) <= v { lower = mid } else { upper = mid }
        }
        let ix = lower * stride + i
        let dx = a - Double(i)
        let lowerV = Double(vertices[ix].v)
        let dy = (v - lowerV) / (Double(vertices[ix + stride].v) - lowerV)
        func interpolate(_ key: KeyPath<Vertex, Float>) -> Double {
            func row(_ k: Int) -> Double {
                Double(vertices[k][keyPath: key]) * (1 - dx) + Double(vertices[k + 1][keyPath: key]) * dx
            }
            return row(ix) * (1 - dy) + row(ix + stride) * dy
        }
        return pt(interpolate(\.x), slot + interpolate(\.y))
    }

    func projected(_ rect: CGRect, slot: Double) -> CGRect {
        let a = point(rect.minX, rect.minY, slot)
        let b = point(rect.maxX, rect.maxY, slot)
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    func contains(_ p: CGPoint, _ slot: Double) -> Bool {
        let y = p.y - slot
        guard y >= 0, y <= height, p.x >= 34, p.x <= 356 else { return false }
        let left = point(0, y, slot)
        let right = point(302, y, slot)
        guard p.x >= left.x, p.x <= right.x else { return false }
        let end = point(p.x - 44, height, slot)
        return p.y <= end.y
    }
}

final class Paper {
    let id: UUID
    let version = UUID()
    let seed: UInt32
    let body: Content
    let layout: Layout
    let stock: Bitmap
    let imprintImage: CGImage
    let master: CGImage
    let options: Set<Item>
    let tips: [Tip]
    let summary: String
    var height: Double { layout.height }

    // Rest-state hit testing uses the same free-end grid as the rasterizers.
    let surface: Surface

    init(
        _ body: Content, _ options: Set<Item> = Item.normal, _ roll: Roll = .warm, _ seed: UInt32 = 42,
        id: UUID = UUID(), proof: Bool = false, help: URL? = nil
    ) {
        self.body = body
        self.seed = seed
        self.id = id
        self.options = options
        let l: Layout
        switch body {
        case .welcome: l = Layout(height: 346)
        case .overview(let overview): l = Layout(height: overview.height(footer: options.contains(.footer)))
        case .daily(let s, _): l = Layout(s, options)
        case .taxi(let t): l = Layout(t, options)
        case .loading: l = Layout(height: 148)
        case .error: l = Layout(height: 248)
        }
        layout = l
        surface = Surface(l.height)
        let h = l.height
        let b = Bitmap(302, h, 3)
        let m = Bitmap(302, h, 3)
        b.draw { p in if h <= 811 { p.image(rollImage, boxRect(0, h - 811, 302, 811)) } else { p.stock(h) } }
        var zones = [Tip]()
        var label = ""
        m.draw(roll == .white) { p in
            switch body {
            case .welcome(let info): p.welcomeReceipt(info, &zones, &label)
            case .overview(let overview): p.overviewReceipt(overview, options, &zones, &label)
            case .daily(let s, let mark):
                if s.origin != nil {
                    p.planReceipt(s, l, options, &zones, &label)
                } else {
                    let code = ReceiptCode(s, proof: proof, help: help)
                    p.daily(s, l, options, mark.localized, code, &zones, &label)
                }
            case .taxi(let trip):
                label = L10n.text("演示数据", "Demo data")
                p.taxi(trip.localized, l, options, &zones, &label)
            case .loading, .error:
                p.header(plan: L10n.text("用量", "USAGE"), badge: "AI")
                p.dash(89)
                if case .error(let reason) = body {
                    let title = L10n.text("暂时读不到用量", "Usage unavailable")
                    let retry = L10n.text("点击重试", "Click to retry")
                    label = [title, reason, retry].joined(separator: L10n.text("。", ". "))
                    p.text(title, 151, 113, 17, .heavy, .center)
                    p.text(reason, 151, 146, 13, .medium, .center, 250)
                    p.text(
                        L10n.text("请稍后重试或切换数据源", "Try later or change the data source"),
                        151, 169, 13, .medium, .center, 250)
                    p.dash(192)
                    p.text(retry, 151, 219, 14, .semibold, .center)
                } else {
                    label = L10n.text("正在读取用量", "Loading usage")
                    p.text(label, 140, 116, 15, .bold, .center, 115)
                }
            }
        }
        let stop = l.foot == 0 || !options.contains(.footer) ? h : l.foot + (body.taxi ? 41 : 30)
        imprint(
            b.bytes, m.bytes, Int32(b.c.width), Int32(b.c.height), Int32(stop * 3), seed,
            roll == .white ? 1 : 0)
        tips = zones
        summary = label
        stock = b
        imprintImage = m.image
        master = b.image
    }

    func thermalBitmap() -> ThermalBitmap {
        let scale = Double(imprintImage.width) / 302.0
        let insetX = Int((12.0 * scale).rounded())
        let cropWidth = max(1, imprintImage.width - insetX * 2)
        let cropRect = CGRect(x: insetX, y: 0, width: cropWidth, height: imprintImage.height)
        let cropped = imprintImage.cropping(to: cropRect) ?? imprintImage
        let targetWidth = X6Protocol.dotWidth
        let contentScale = Double(targetWidth) / Double(cropped.width)
        let topMarginPx = Int((6.0 * (Double(targetWidth) / (302.0 - 24.0))).rounded())
        let scaledHeight = max(1, Int((Double(cropped.height) * contentScale).rounded()))
        let targetHeight = topMarginPx + scaledHeight
        var pixels = [UInt8](repeating: 255, count: targetWidth * targetHeight)
        pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress,
                let context = CGContext(
                    data: base, width: targetWidth, height: targetHeight, bitsPerComponent: 8,
                    bytesPerRow: targetWidth, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
            context.interpolationQuality = .high
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: targetWidth, height: scaledHeight))
        }
        return ThermalBitmap.fromGrayscale(
            pixels, width: targetWidth, height: targetHeight, trimTrailingBlank: true, bottomPadding: 12)
    }

    func cpu(_ pose: Pose = rest, _ progress: Double = 1, _ scale: Double = 2) -> CGImage {
        let bitmap = Bitmap(470, height + 112, scale)
        let w = Int32(bitmap.c.width)
        let h = Int32(bitmap.c.height)
        var verts = [Vertex](repeating: Vertex(), count: Int(vertexCount))
        let n = mesh(&verts, pose, height, progress, scale, w, 0)
        raster(bitmap.bytes, w, h, verts, n, stock.bytes, Int32(master.width), Int32(master.height))
        return bitmap.image
    }

    func photo() -> CGImage { ReceiptPhoto(master: master).render(stock.bytes) }
}

/// A background export owns an immutable RGBA snapshot. The main thread keeps
/// the CGContext used by the live renderer and may replace the displayed paper.
struct ReceiptPhoto: Sendable {
    let master: CGImage

    func encoded() -> Data? {
        guard master.bytesPerRow == master.width * 4, let data = master.dataProvider?.data,
            CFDataGetLength(data) >= master.height * master.bytesPerRow, let bytes = CFDataGetBytePtr(data)
        else { return nil }
        let photo = withExtendedLifetime(data) { render(bytes) }
        return Task.isCancelled ? nil : png(photo)
    }

    fileprivate func render(_ bytes: UnsafePointer<UInt8>) -> CGImage {
        let scale = 3.0
        let width = Double(master.width) / scale
        let height = Double(master.height) / scale
        let w = Int32(master.width)
        let h = Int32(master.height)
        let sheet = Bitmap(width, height, scale)
        var vertices = [Vertex](repeating: Vertex(), count: Int(vertexCount))
        // Leave a narrow transparent margin around the torn edge and shadow.
        let paperScale = scale * 0.93
        let rows = mesh(&vertices, rest, height, 1, paperScale, w, 1)
        raster(sheet.bytes, w, h, vertices, rows, bytes, w, h)
        ripTop(sheet.bytes, w, h, paperScale)
        let photo = Bitmap(width, height, scale)
        let gray = 20.0 / 255
        let shadow = CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 0.32)
        photo.c.setShadow(offset: CGSize(width: 0, height: -5), blur: 13, color: shadow)
        Pen(photo.c).image(sheet.image, boxRect(0, 0, width, height))
        return photo.image
    }
}
let rest = Pose(time: 1.5, tear: 0, gripX: 0, gripY: 0, dragX: 0, flick: 0, pull: 0)
