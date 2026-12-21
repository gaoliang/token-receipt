import AVFoundation
import AppKit
import ReceiptCore
import Thermal

private let ivory = 0xf9f5ed
private let slate = 0x202724
private let mint = 0xc4d5d0
private let apricot = 0xffbc71
private let devices = [
    Head(), Head(skin: .metal, dial: demonstration, flip: 1, drawer: 158),
    Head(skin: .sea, main: .back, led: 0x42f8ad),
]
private let iconImage = appIcon()

extension Pen {
    func backdrop(_ area: CGRect, _ rail: Double) {
        grad(area, [0xf0ede5, 0xe0e0da, 0xcfd5d1])
        grad(boxRect(0, 0, rail, area.height), [0x27403f, 0x1c3333, 0x182d2e])
        speckle(area, 0.065)
    }

    func wordmark(_ x: Double, _ y: Double, _ size: Double) {
        image(iconImage, boxRect(x, y, size, size))
        text("Token 小票", x + size * 1.12, y + size * 0.40, size * 0.37, .heavy, .left, 420, ivory, false, 0.6)
        text(
            "TOKEN RECEIPT", x + size * 1.14, y + size * 0.79, size * 0.155, .bold, .left, 420, mint, true,
            1.8)
    }

    func statusBar(_ x: Double, _ y: Double, _ value: String, _ active: Bool, _ size: Double) {
        smile(x, y, size, ivory)
        if active {
            fill(boxRect(x + size * 0.70, y + 1, size * 0.3, size * 0.3), 0xffca19, 1, size * 0.15)
            line(boxRect(x + size * 0.70, y + 1, size * 0.3, size * 0.3), size * 0.15, 0x372000, 1)
        }
        text(value, x + size * 1.28, y + size / 2, size * 0.74, .medium, .left, 330, ivory, true)
    }
}

func overview(_ first: Paper, _ all: Paper, _ taxi: Paper) -> CGImage {
    let board = Bitmap(2050, 1550, 2)
    let papers = [first, all, taxi]
    let images = zip(papers, devices).map { preview($0, $1, 3) }
    board.draw { p in
        p.backdrop(boxRect(0, 0, 2050, 1550), 503)
        p.wordmark(43, 56, 114)
        p.text("大模型，开小票。", 57, 244, 32, .heavy, .left, 410, ivory, false, 1)
        p.text("Big models. Little receipts.", 57, 296, 19, .medium, .left, 409, mint, true)
        for y in [370.0, 723, 1326] { p.segment(57, y, 446, y, ivory, 1, 0.3) }
        p.text("菜单栏", 57, 437, 26, .bold, .left, 400, ivory)
        for (i, title) in ["今日", "本月", "日月同显", "打表中"].enumerated() {
            let y = 489 + Double(i) * 53
            p.statusBar(56, y, ["日 $27.55", "月 $270.54", "日 $27.55  月 52.0%", ""][i], i == 3, 30)
            p.text(title, 440, y + 15, 17, .semibold, .right, 100, mint)
        }
        p.text("右键快捷操作", 57, 782, 26, .bold, .left, 400, ivory)
        p.grad(boxRect(57, 836, 388, 424), [0xfbfaf6, 0xe9e6e0], 19)
        let menu = [
            ("stopwatch", "开始打表"), ("arrow.clockwise", "刷新用量并打单"), ("doc.on.doc", "复制小票图片"),
            ("square.and.arrow.down", "保存到下载文件夹"), ("list.bullet.rectangle", "票面内容"),
            ("menubar.rectangle", "菜单栏 · 今日用量"), ("bell", "用量提醒 · 每 $100"), ("questionmark.circle", "说明与反馈"),
        ]
        for (i, item) in menu.enumerated() {
            let y = 874 + Double(i) * 48.5 + (i >= 4 ? 11 : 0)
            p.symbol(item.0, boxRect(81, y - 10, 21, 21), slate)
            p.text(item.1, 124, y, 20, .semibold, .left, 274, slate)
            if (4...6).contains(i) { p.symbol("chevron.right", boxRect(406, y - 7, 12, 14), 0x496c66) }
        }
        p.segment(78, 1048, 424, 1048, slate, 1, 0.25)
        p.text("开工打表，收工打票。", 57, 1401, 28, .heavy, .left, 410, apricot, false, 1)
        p.text("macOS     /     模拟数据", 57, 1460, 18, .semibold, .left, 410, mint, true)
        for i in 0..<3 {
            let x = 565 + Double(i) * 499
            p.text(["日常小票", "打表计费", "行程小票"][i], x, 76, 30, .heavy, .left, 422, slate, false, 1)
            p.text(
                ["01   陶瓷白  ·  经典暖纸", "02   石墨金属  ·  便利店白", "03   海盐青  ·  便利店白"][i], x, 121, 17, .bold, .left,
                420, 0x4b706b, true)
            p.image(images[i], boxRect(x - 38, 157.5, 487.5, Double(images[i].height) * 1.25 / 3))
        }
        func detail(_ x: Double, _ y: Double, _ h: Double, _ title: String, _ body: () -> Void) {
            p.text(title, x, y - 37, 17, .bold, .left, 420, 0x4b706b, true)
            p.group {
                let r = boxRect(x, y, 417, h)
                p.fill(r, 0x778b87, 1, 20)
                p.c.addPath(p.path(r, 20))
                p.c.clip()
                body()
            }
        }
        detail(562, 1301, 165, "04   票尾彩蛋与断口") {
            p.image(images[0], boxRect(512, 1301 - 704 * 1.32, 390 * 1.32, 856 * 1.32))
        }
        detail(1562, 801, 489, "05   撕下的行程票") {
            p.image(taxi.photo(), boxRect(1579, 819, 383, 449))
        }
        detail(1562, 1377, 110, "06   热敏油墨与印章") {
            p.image(first.master, boxRect(1408, 1377 - 665 * 1.89, 302 * 1.89, 760 * 1.89))
        }
    }
    return board.image
}

/// The offline camera uses the same material coordinates, motor curves and flight transform as the panel.
private final class Camera {
    let daily: Paper
    let taxi: Paper
    let still: CGImage
    let short: CGImage
    let base: CGImage

    init(_ d: Paper, _ t: Paper) {
        daily = d
        taxi = t
        still = d.cpu()
        short = t.cpu()
        let b = Bitmap(1920, 1200)
        b.draw { p in
            p.backdrop(boxRect(0, 0, 1920, 1200), 870)
            p.wordmark(82, 78, 110)
            p.fill(boxRect(870, 0, 1050, 61), 0x364c4a)
            p.text("演示数据", 936, 31, 17, .semibold, .left, 200, mint)
            p.text("17:02", 1854, 31, 20, .bold, .right, 120, ivory, true)
            p.text("大模型，开小票。", 111, 1040, 30, .bold, .left, 675, ivory)
            p.text("Big models. Little receipts.", 111, 1096, 18, .medium, .left, 672, mint, true)
        }
        base = b.image
    }

    func draw(_ p: Pen, _ t: Double) {
        func ramp(_ start: Double, _ duration: Double) -> Double { min(1, max(0, (t - start) / duration)) }
        func ease(_ start: Double, _ duration: Double) -> Double {
            let u = ramp(start, duration)
            return u * u * (3 - 2 * u)
        }
        let times = [0.0, 3.55, 5.54, 8.32, 11.25, 13.75, 16.3]
        let phase = (0..<6).last { t >= times[$0] } ?? 0
        let title = ["日常小票", "开始打表", "查看本趟", "结束打票", "撕下行程票", "回到日常票"][phase]
        let detail = [
            "看今天花了多少，钱花在哪儿。", "点一下机身右侧的黄色秒表。", "点亮着的读数，展开计价器。", "这段时间，两个工具共花了 $3.27。", "往下拉，松手。复制并飞入下载。",
            "打完一趟，日常小票照样用。",
        ][phase]
        let running = t >= 4.13 && t < 8.74
        p.image(base, boxRect(0, 0, 1920, 1200))
        p.statusBar(1331, 17, "日 $27.55", running, 27)
        p.text(String(format: "%02d    /    06", phase + 1), 111, 433, 27, .bold, .left, 560, apricot, true)
        p.text(title, 111, 558, 78, .heavy, .left, 680, ivory, false, 2)
        p.text(detail, 111, 679, 31, .medium, .left, 688, mint)
        if phase == 2 { p.text("模拟时间快进至 42 分 18 秒", 111, 759, 24, .bold, .left, 600, apricot) }
        for i in 0..<6 {
            let x = 111 + 108 * Double(i)
            p.fill(boxRect(x, 906, 96, 4), ivory, 0.23)
            p.fill(boxRect(x, 906, 96 * ramp(times[i], times[i + 1] - times[i]), 4), apricot)
        }
        let focus = ease(8.79, 0.48) - ease(13.44, 0.4)
        let scale = 1.28 + 0.55 * focus
        let offset = 74 + 80 * focus
        let isTrip = t >= 8.98 && t < 13.85
        var head = Head(main: isTrip ? .back : .reprint, led: isTrip ? 0x42f8ad : 0xffba3d)
        if t >= 4.13 && t < 8.98 {
            head.dial = t < 5.5 ? Dial(status: "16:20:00 更新 · 含同期任务，账单可能延迟") : demonstration
            if t >= 8.74 { head.dial?.finishing = true }
        }
        head.flip = turn(t - 4.13) - turn(t - 8.98)
        let drawer = 158 * (1 - pow(1 - ramp(5.88, 0.24), 3)) * pow(1 - ramp(8.74, 0.24), 3)
        head.drawer = drawer
        if t > 8.64 && t < 8.74 { head.pressed = .finish }
        var pose = rest
        let seconds = t - (t >= 13.85 ? 13.85 : (isTrip ? 8.98 : 1.17))
        if t >= 1.17 && seconds >= 0 && seconds < 1.5 {
            pose.time = seconds
            head.dim = seconds < 1 && Int(seconds * 13) % 2 == 1
        }
        let sheet = isTrip ? taxi : daily
        let h = sheet.height
        let grip = ease(11.85, 0.69)
        if isTrip && t >= 11.85 {
            pose.gripX = 0.6
            pose.gripY = 0.82
            pose.dragX = 28 * grip
            pose.pull = 57 * grip
            pose.flick = 0.45
            pose.tear = ramp(12.54, 0.94)
        }
        let start = pt(1395, 1200 - offset - (head.slot + h / 2) * scale)
        let f = Flight(pose, start, pt(1803, 98), scale, true)
        p.move(1395, offset) {
            p.c.scaleBy(x: scale, y: scale)
            p.move(-195, 0) { head.draw(p) }
        }
        if f.alpha > 0 {
            let image =
                pose.time < 1.5 || pose.pull > 0
                ? sheet.cpu(pose, advance(pose.time)) : (isTrip ? short : still)
            p.move(f.center.x, 1200 - f.center.y, f.angle) {
                p.c.scaleBy(x: f.scale, y: f.scale)
                p.c.setAlpha(f.alpha)
                p.shadow(7, 8 + pose.pull * 0.09, 0.29) {
                    p.image(image, boxRect(-235, -h / 2, 470, h + 112))
                }
            }
        }
        if isTrip && f.q > 0.42 {
            let a = min(1, (f.q - 0.42) / 0.21)
            let pulse = max(0, 1 - 14 * abs(pose.tear - 0.914))
            p.move(1803, 1102) {
                p.c.setAlpha(a * min(1, 14 * (1 - pose.tear)))
                let z = 0.74 + 0.26 * a + 0.15 * pulse
                p.c.scaleBy(x: z, y: z)
                p.symbol("folder.fill", boxRect(-35, -35, 70, 70), 0x213c3b)
                p.symbol("arrow.down", boxRect(-12, -10, 24, 26), ivory)
            }
        }
        func ring(_ x: Double, _ y: Double, _ u: Double) {
            let r = 15 + 23 * u
            p.line(boxRect(x - r, y - r, r * 2, r * 2), r, 0xf4a532, 3, 1 - u)
            p.fill(boxRect(x - 12, y - 12, 24, 24), 0xffae35, 0.8 * (1 - u), 12)
        }
        for (when, x, y) in [(1.17, 195.0, -35.0), (4.13, 376, 29), (5.88, 116, 34), (8.74, 271, 188)]
        where t >= when - 0.1 && t < when + 0.36 {
            ring(1395 + (x - 195) * scale, offset + y * scale, ramp(when - 0.1, 0.46))
        }
        if t >= 11.8 && t < 12.7 {
            ring(
                1395 + (91 + 28 * grip) * scale, offset + (head.slot + 292 + 24 * grip) * scale,
                ramp(12.54, 0.16))
        }
    }
}

private func soundtrack() -> Data {
    var track = [Int16](repeating: 0, count: 391200)
    for (start, sound, volume) in [
        (1.17, Sound.feed, 0.22), (8.98, .feed, 0.22), (12.54, .tear, 0.20), (13.85, .feed, 0.22),
    ] {
        let data = sound.wav()
        data.withUnsafeBytes { bytes in
            let audio = bytes.bindMemory(to: Int16.self).dropFirst(22)
            let offset = Int((24000 * start).rounded())
            for (i, x) in audio.enumerated() { track[offset + i] = Int16(Double(x) * volume) }
        }
    }
    var wav = Data(Sound.feed.wav().prefix(44))
    for (i, n) in [(4, track.count * 2 + 36), (40, track.count * 2)] {
        withUnsafeBytes(of: UInt32(n).littleEndian) { wav.replaceSubrange(i..<(i + 4), with: $0) }
    }
    track.withUnsafeBytes { wav.append(contentsOf: $0) }
    return wav
}

@MainActor func movie(_ a: Paper, _ b: Paper, _ root: URL, _ dir: URL) async throws {
    let camera = Camera(a, b)
    let scratch = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let video = scratch.appendingPathComponent("frames.mov")
    let audio = scratch.appendingPathComponent("track.wav")
    try soundtrack().write(to: audio)
    let writer = try AVAssetWriter(outputURL: video, fileType: .mov)
    let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1200,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000],
        ])
    let pixel = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1200,
        ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? CheckFailed.mismatch("视频编码器") }
    writer.startSession(atSourceTime: .zero)
    for i in 0..<978 {
        try autoreleasepool {
            while !input.isReadyForMoreMediaData && writer.status == .writing {
                Thread.sleep(forTimeInterval: 0.002)
            }
            var buf: CVPixelBuffer?
            guard let pool = pixel.pixelBufferPool,
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buf) == kCVReturnSuccess, let buf
            else { throw CheckFailed.mismatch("帧缓冲") }
            CVPixelBufferLockBaseAddress(buf, [])
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            let c = CGContext(
                data: CVPixelBufferGetBaseAddress(buf), width: 1920, height: 1200, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buf), space: rgb, bitmapInfo: info)!
            c.translateBy(x: 0, y: 1200)
            c.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
            camera.draw(Pen(c), Double(i) / 60)
            NSGraphicsContext.restoreGraphicsState()
            CVPixelBufferUnlockBaseAddress(buf, [])
            guard pixel.append(buf, withPresentationTime: CMTime(value: Int64(i), timescale: 60)) else {
                throw writer.error ?? CheckFailed.mismatch("写入视频帧")
            }
        }
    }
    let duration = CMTime(value: 978, timescale: 60)
    writer.endSession(atSourceTime: duration)
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? CheckFailed.mismatch("视频写入失败") }
    let mix = AVMutableComposition()
    for (url, kind) in [(video, AVMediaType.video), (audio, .audio)] {
        let source = AVURLAsset(url: url)
        guard let src = try await source.loadTracks(withMediaType: kind).first,
            let track = mix.addMutableTrack(
                withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw CheckFailed.mismatch("音视频轨道") }
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: src, at: .zero)
    }
    guard let session = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetHighestQuality) else {
        throw CheckFailed.mismatch("视频合成")
    }
    let final = scratch.appendingPathComponent("Token-Receipt.mp4")
    session.outputURL = final
    session.outputFileType = .mp4
    session.shouldOptimizeForNetworkUse = true
    await session.export()
    guard session.status == .completed else { throw session.error ?? CheckFailed.mismatch("混音失败") }
    try Data(contentsOf: final).write(
        to: root.appendingPathComponent(final.lastPathComponent), options: .atomic)
    print("MOVIE OK")
}
