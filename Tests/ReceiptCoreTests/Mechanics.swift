import CryptoKit
import Foundation
import ReceiptCore
import Testing
import Thermal

@Test func waveforms() {
    for (s, hash) in [
        (Sound.feed, "b9f9b4b17a9e5cc189472ba55c02474cdb5bb8ed7593d169c8511afeaab8dc7f"),
        (.tear, "5921d50075fcd9d6b0b7ec04935b28c4f38d119654ddc384a485d30ed7ad36ce"),
    ] {
        let wav = s.wav()
        #expect(wav.count == 44 + (s == .feed ? 54720 : 12000))
        let digest = SHA256.hash(data: wav.dropFirst(44)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == hash)
    }
}
@Test func pulls() {
    var g = Grip(CGPoint(x: 198, y: 671), 0, 64, 760)
    g.update(CGPoint(x: 158, y: 677), 0.1)
    #expect(g.pose.dragX < -20)
    g.update(CGPoint(x: 234, y: 686), 0.2)
    #expect(g.pose.dragX > 20)
    #expect(g.bounce(0.45).pull == 0)
    g.update(CGPoint(x: 236, y: 728), 0.25)
    #expect(g.shouldTear)
    g.update(CGPoint(x: 198, y: 701), 0.35, release: true)
    #expect(!g.shouldTear)
    #expect(g.didDrag)
}

@Test func materialCoordinatesStayWithPaper() {
    var points = [Vertex](repeating: Vertex(), count: Int(vertexCount))
    var indices = [UInt16](repeating: 0, count: Int(indexCount))
    triangles(&indices)
    #expect(indices.max() == UInt16(vertexCount - 1))
    for time in [0.315, 0.48, 0.675, 0.81, 1.0, 1.5] {
        var pose = Pose()
        pose.time = time
        let n = Int(mesh(&points, pose, 760, advance(time), 2, 940, 0))
        #expect(n > 30 && n <= Int(maxRows))
        for (column, offset) in [(17, 15), (75, 30)] {
            let v = points[(n - offset) * (Int(columns) + 1) + column]
            #expect(abs(Double(v.u) - (Double(column) * 906 / 96 - 0.5)) < 0.0001)
            #expect(abs(Double(v.v) - ((760 - Double(offset) * 3.75) * 3 - 0.5)) < 0.0001)
            #expect(v.y.isFinite && v.light.isFinite)
        }
    }
}

@Test func exportedTearIsShallowAndAntialiased() {
    let w = 906
    let h = 180
    var sheet = [UInt8](repeating: 255, count: w * h * 4)
    let scale = 3.0 * 0.93
    ripTop(&sheet, Int32(w), Int32(h), scale)
    var heights = [Int]()
    var partial = 0
    for x in 0..<w {
        guard let y = (0..<h).first(where: { sheet[($0 * w + x) * 4 + 3] > 0 }) else { continue }
        heights.append(y)
        let index = (y * w + x) * 4
        if sheet[index + 3] < 255 { partial += 1 }
        #expect(sheet[index] == sheet[index + 3])
    }
    #expect(heights.count == w && partial > w * 9 / 10)
    #expect(Double((heights.max() ?? h) - (heights.min() ?? 0)) / scale < 3)
}
