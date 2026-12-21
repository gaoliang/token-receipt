import AppKit
import ImageIO
import ReceiptCore
import UniformTypeIdentifiers

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let ink = 0x151513

func color(_ v: Int, _ a: Double = 1) -> NSColor {
    NSColor(
        srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255,
        alpha: a)
}

func boxRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}

func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

struct RandomStream {
    var seed: UInt32

    mutating func u() -> Double {
        seed = 1_664_525 &* seed &+ 1_013_904_223
        return Double(seed >> 12) / 1_048_576
    }

    mutating func jitter(_ a: Double) -> Double { (u() * 2 - 1) * a }
}

struct Bitmap {
    let c: CGContext
    var bytes: UnsafeMutablePointer<UInt8> { c.data!.assumingMemoryBound(to: UInt8.self) }
    var image: CGImage { c.makeImage()! }

    init(_ width: Double, _ height: Double, _ scale: Double = 1) {
        let w = Int((width * scale).rounded())
        let h = Int((height * scale).rounded())
        c = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: rgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: Double(h))
        c.scaleBy(x: scale, y: -scale)
    }

    func draw(_ white: Bool = false, _ paint: (Pen) -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        paint(Pen(c, white: white))
        NSGraphicsContext.restoreGraphicsState()
    }
}

func png(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
}

func asset(_ name: String) -> URL? {
    if let u = Bundle.main.resourceURL?.appendingPathComponent("Assets/" + name),
        FileManager.default.fileExists(atPath: u.path)
    {
        return u
    }
    #if SWIFT_PACKAGE && !RECEIPT_APP_BUNDLE && !SWIFT_MODULE_RESOURCE_BUNDLE_UNAVAILABLE
        if Bundle.main.bundleURL.pathExtension != "app" {
            return Bundle.module.resourceURL?.appendingPathComponent("Assets/" + name)
        }
    #endif
    return Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(
        "TokenReceipt_TokenReceipt.bundle/Contents/Resources/Assets/" + name)
}

enum Align { case left, center, right }
enum TextOverflow { case condense, truncateTail }

final class Pen {
    let c: CGContext
    let white: Bool

    init(_ c: CGContext, white: Bool = false) {
        self.c = c
        self.white = white
    }

    func group(_ body: () -> Void) {
        c.saveGState()
        body()
        c.restoreGState()
    }

    func move(_ x: Double, _ y: Double, _ angle: Double = 0, _ body: () -> Void) {
        group {
            c.translateBy(x: x, y: y)
            c.rotate(by: angle)
            body()
        }
    }

    func shadow(_ y: Double, _ blur: Double, _ a: Double, _ v: Int = 0x110C05, _ body: () -> Void) {
        group {
            let s = hypot(c.ctm.a, c.ctm.b)
            c.setShadow(offset: CGSize(width: 0, height: -y * s), blur: blur * s, color: color(v, a).cgColor)
            body()
        }
    }

    func path(_ r: CGRect, _ radius: Double = 0) -> CGPath {
        CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    func fill(_ r: CGRect, _ v: Int = ink, _ a: Double = 1, _ radius: Double = 0) {
        c.setFillColor(color(v, a).cgColor)
        if radius == 0 {
            c.fill(r)
        } else {
            c.addPath(path(r, radius))
            c.fillPath()
        }
    }

    func line(_ r: CGRect, _ radius: Double, _ v: Int, _ w: Double = 1, _ a: Double = 1) {
        c.addPath(path(r, radius))
        stroke(v, w, a)
    }

    func stroke(_ v: Int, _ w: Double = 1, _ a: Double = 1) {
        c.setLineWidth(w)
        c.setStrokeColor(color(v, a).cgColor)
        c.strokePath()
    }

    func segment(
        _ x: Double, _ y: Double, _ xx: Double, _ yy: Double, _ v: Int = ink, _ w: Double = 1, _ a: Double = 1
    ) {
        c.move(to: pt(x, y))
        c.addLine(to: pt(xx, yy))
        stroke(v, w, a)
    }

    func grad(
        _ r: CGRect, _ colors: [Int], _ radius: Double = 0, _ across: Bool = false, _ alphas: [Double] = []
    ) {
        let g = CGGradient(
            colorsSpace: rgb,
            colors: colors.enumerated().map { color($1, alphas.isEmpty ? 1 : alphas[$0]).cgColor } as CFArray,
            locations: nil)!
        group {
            c.addPath(path(r, radius))
            c.clip()
            c.drawLinearGradient(
                g, start: r.origin, end: across ? pt(r.maxX, r.minY) : pt(r.minX, r.maxY), options: [])
        }
    }

    func image(_ img: CGImage, _ r: CGRect) {
        group {
            c.translateBy(x: r.minX, y: r.maxY)
            c.scaleBy(x: 1, y: -1)
            c.draw(img, in: boxRect(0, 0, r.width, r.height))
        }
    }

    func text(
        _ s: String, _ x: Double, _ y: Double, _ size: Double, _ weight: NSFont.Weight = .medium,
        _ align: Align = .left, _ maxW: Double = 500, _ v: Int = ink, _ mono: Bool = false,
        _ kern: Double = 0, _ fontName: String? = nil, _ alpha: Double = 1,
        overflow: TextOverflow = .condense
    ) {
        let name =
            fontName
            ?? (white
                ? (mono
                    ? (size >= 13 && weight.rawValue >= NSFont.Weight.semibold.rawValue
                        ? "Menlo-Bold" : "Menlo-Regular")
                    : (weight.rawValue >= NSFont.Weight.bold.rawValue
                        ? "HiraginoSansGB-W6" : "HiraginoSansGB-W3")) : "")
        let f =
            (!name.isEmpty ? NSFont(name: name, size: size) : nil)
            ?? (mono
                ? .monospacedSystemFont(ofSize: size, weight: weight)
                : .systemFont(ofSize: size, weight: weight))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: f, .foregroundColor: color(v, alpha), .kern: kern,
        ]
        var str = NSAttributedString(string: s, attributes: attributes)
        if overflow == .truncateTail && str.size().width > maxW {
            // Count grapheme clusters, not UTF-16 positions, to keep emoji and
            // combining marks intact. Monetary amounts use the full string.
            var lower = 0
            var upper = s.count
            while lower + 1 < upper {
                let mid = (lower + upper) / 2
                let candidate = String(s.prefix(mid)) + "…"
                if (candidate as NSString).size(withAttributes: attributes).width <= maxW {
                    lower = mid
                } else {
                    upper = mid
                }
            }
            str = NSAttributedString(string: String(s.prefix(lower)) + "…", attributes: attributes)
        }
        let sz = str.size()
        let xx = align == .center ? -sz.width / 2 : (align == .right ? -sz.width : 0)
        move(x, y) {
            c.scaleBy(x: min(1, maxW / max(1, sz.width)), y: 1)
            str.draw(at: pt(xx, -sz.height / 2))
        }
    }

    func symbol(_ name: String, _ r: CGRect, _ v: Int) {
        guard
            let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .bold))
        else { return }
        let tmp = Bitmap(96, 96)
        let sz = icon.size
        let s = 96 / max(sz.width, sz.height)
        tmp.draw { p in
            icon.draw(
                in: boxRect(0, 0, s * sz.width, s * sz.height), from: .zero, operation: .sourceOver,
                fraction: 1, respectFlipped: true, hints: nil)
            p.c.setBlendMode(.sourceIn)
            p.fill(boxRect(0, 0, 96, 96), v)
        }
        var x = 96
        var y = 96
        var m = 0
        var n = 0
        let data = tmp.bytes
        for j in 0..<96 {
            for i in 0..<96 where data[4 * (96 * j + i) + 3] > 48 {
                x = min(x, i)
                m = max(m, i)
                y = min(y, j)
                n = max(n, j)
            }
        }
        guard m >= x, n >= y,
            let crop = tmp.image.cropping(
                to: boxRect(Double(x), Double(y), Double(m - x + 1), Double(n - y + 1)))
        else { return }
        let ratio = min(r.width / Double(crop.width), r.height / Double(crop.height))
        let w = Double(crop.width) * ratio
        let h = Double(crop.height) * ratio
        image(crop, boxRect(r.midX - w / 2, r.midY - h / 2, w, h))
    }

    func smile(_ x: Double, _ y: Double, _ size: Double, _ v: Int = ink) {
        move(x, y) {
            c.scaleBy(x: size / 18, y: size / 18)
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            fill(boxRect(0.5, 1, 17, 4), v, 1, 1.55)
            c.move(to: pt(2.5, 4))
            c.addLine(to: pt(15.5, 4))
            for i in 0...6 { c.addLine(to: pt(15.5 - Double(i) * 13 / 6, i % 2 == 0 ? 17 : 15.25)) }
            c.closePath()
            c.fillPath()
            c.setBlendMode(.clear)
            fill(boxRect(2, 3, 14, 1.25), 0, 1, 0.5)
            for i in [5.0, 11] { fill(boxRect(i, 6, 2, 2.8), 0, 1, 0.9) }
            c.setLineCap(.round)
            c.move(to: pt(6, 10.55))
            c.addCurve(to: pt(12, 10.55), control1: pt(7.15, 12.85), control2: pt(10.85, 12.85))
            stroke(0, 1.48)
            c.endTransparencyLayer()
        }
    }
}

func grain(_ seed: UInt32 = 71299) -> CGImage {
    let img = Bitmap(384, 384)
    var r = RandomStream(seed: seed)
    let p = img.bytes
    for i in stride(from: 0, to: 384 * 384 * 4, by: 4) {
        let n = UInt8(127 * (r.u() + r.u()))
        p[i] = n
        p[i + 1] = n
        p[i + 2] = n
        p[i + 3] = 255
    }
    return img.image
}
let noise = grain()

extension Pen {
    func speckle(_ r: CGRect, _ a: Double) {
        group {
            c.setAlpha(a)
            c.setBlendMode(.softLight)
            c.clip(to: r)
            c.draw(noise, in: boxRect(0, 0, 192, 192), byTiling: true)
        }
    }
}
