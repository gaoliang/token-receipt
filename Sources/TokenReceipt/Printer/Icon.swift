import AppKit

func appIcon() -> CGImage {
    let b = Bitmap(256, 256, 4)
    b.draw { p in
        let r = boxRect(23, 21, 210, 210)
        p.shadow(4, 6, 0.32) { p.grad(r, [0x2F4850, 0x152932, 0x13232C], 48) }
        p.c.addPath(p.path(r, 48))
        p.c.clip()
        p.grad(boxRect(23, 21, 210, 119), [0xffffff, 0xf3f0e8, 0xdbd7c9, 0x858272], 19)
        p.fill(boxRect(23, 43, 210, 1), 0, 0.14)
        p.fill(boxRect(23, 44, 210, 1), 0xffffff, 0.72)
        for i in 0..<5 {
            p.grad(boxRect(52 + 10 * Double(i), 60, 5.5, 23), [0x221e18, 0x686456, 0x211e17], 2.75)
        }
        p.grad(boxRect(137, 65, 12, 12), [0x18503c, 0x4ddf9c, 0x11513e], 6)
        p.fill(boxRect(140, 67, 5, 2), 0xffffff, 0.65, 1)
        p.shadow(2, 3, 0.5) { p.fill(boxRect(160, 63, 40, 26), 0x932708, 1, 9) }
        p.grad(boxRect(160, 57, 40, 26), [0xff9c57, 0xff6b1a, 0xed3b08], 9)
        p.grad(boxRect(40, 99, 176, 26), [0x171513, 0x57534b, 0x191713], 9)
        p.fill(boxRect(44, 103, 168, 16), 0x090906, 1, 6)
        p.fill(boxRect(48, 108, 160, 1), 0xffffff, 0.5)
        let path = CGMutablePath()
        path.move(to: pt(61, 111))
        path.addLine(to: pt(195, 111))
        for i in 0...16 { path.addLine(to: pt(195 - 134 * Double(i) / 16, i % 2 == 0 ? 211 : 204)) }
        path.closeSubpath()
        p.shadow(4, 5, 0.6) {
            p.c.addPath(path)
            p.c.setFillColor(color(0xfffdf6).cgColor)
            p.c.fillPath()
        }
        p.grad(boxRect(61, 111, 134, 24), [0x736f65, 0xf5f3ec, 0xfffdf6])
        for x in [95.0, 146] { p.fill(boxRect(x, 133, 14, 21), ink, 1, 2) }
        for x in [95.0, 149] { p.fill(boxRect(x, 164, 11, 11)) }
        p.fill(boxRect(106, 175, 43, 11))
        p.speckle(r, 0.045)
    }
    return b.image
}
