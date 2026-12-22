import AppKit
import CryptoKit
import ReceiptCore
import Thermal
import Vision

func preview(_ paper: Paper, _ head: Head, _ scale: Double = 2, _ t: Double = 1.5) -> CGImage {
    let b = Bitmap(390, paper.height + 96 + head.drawer, scale)
    var pose = rest
    pose.time = t
    let img = paper.cpu(pose, advance(t), scale)
    b.draw { p in
        let showFlag: Bool
        switch paper.body {
        case .daily(let value, _): showFlag = value.origin == nil || value.origin == .live
        case .welcome: showFlag = false
        default: showFlag = true
        }
        head.draw(p, scale, showFlag: showFlag)
        p.shadow(7, 8, 0.29) { p.image(img, boxRect(-40, head.slot, 470, paper.height + 112)) }
    }
    return b.image
}

var demonstration: Dial {
    Dial(
        name: L10n.text("搜索改版", "Search redesign"), price: "$3.27", duration: "42:18", tokens: "1.28M",
        count: "12",
        status: L10n.text(
            "17:02:18 更新 · 含同期任务，账单可能延迟", "17:02:18 · Includes concurrent tasks. Billing may lag."))
}

@MainActor func proof(_ path: String) async {
    do {
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func save(_ image: CGImage, _ name: String) throws {
            guard let data = png(image) else { throw CheckFailed.mismatch("编码 " + name) }
            try data.write(to: dir.appendingPathComponent(name + ".png"))
            print(name, image.width, image.height)
        }
        try save(appIcon(), "AppIcon")
        if args.contains("--icon-only") { return }
        let at = argument("--at").flatMap(ISO8601DateFormatter().date) ?? golden
        let seed = argument("--seed").flatMap(UInt32.init) ?? 42
        let scenario = argument("--scenario").flatMap(Scenario.init(rawValue:)) ?? .standard
        let provider = MockProvider(
            scenario.fault ? .standard : scenario, scenario == .threshold ? 9999 : nil)
        let s = try provider.read(Query(Scope(), at))
        let mark: Mark = scenario == .offline ? .stub : .golden
        let first = Paper(.daily(s, mark), Item.normal, .warm, seed, proof: true)
        var tripExample = Trip.example
        tripExample.name = demonstration.name
        let taxi = Paper(.taxi(tripExample), Item.normal, .white, seed)
        let all = Paper(.daily(s, mark), Item.all, .white, seed, proof: true)
        let graphite = Head(skin: .metal, dial: demonstration, flip: 1, drawer: 158)
        let sea = Head(skin: .sea, main: .back, led: 0x42f8ad)
        try save(preview(first, Head(), 1), "1x")
        try save(preview(first, Head()), "2x")
        try save(preview(all, graphite), "drawer")
        try save(preview(taxi, sea), "trip")
        let photo = first.photo()
        let trip = taxi.photo()
        try save(photo, "daily-photo")
        try save(trip, "taxi-photo")
        try save(all.photo(), "all-photo")
        let noStats = Paper(.daily(s, mark), Item.normal.subtracting([.activity]))
        try save(noStats.photo(), "no-stats")
        if scenario == .standard && at == golden {
            try check(
                photo.width == 906 && photo.height == 2280 && all.master.height == 2505 && trip.height == 1062
                    && noStats.master.height == 2208, "导出尺寸")
            let qr = VNDetectBarcodesRequest()
            qr.symbologies = [.qr]
            try VNImageRequestHandler(cgImage: photo).perform([qr])
            try check(qr.results?.first?.payloadStringValue == "TOKEN-RECEIPT-DEMO:2612221702", "实际导出图解码")
        }
        for time in [0.315, 0.675, 1.0, 1.5] { try save(preview(first, Head(), 2, time), "feed-\(time)") }
        for roll in Roll.allCases {
            let a = Paper(.daily(s, mark), Item.normal, roll, seed)
            let b = Paper(.daily(s, mark), Item.normal, roll, seed)
            let c = Paper(.daily(s, mark), Item.normal, roll, seed &+ 1)
            func digest(_ p: Paper) -> SHA256.Digest {
                SHA256.hash(data: Data(bytes: p.stock.bytes, count: p.master.width * p.master.height * 4))
            }
            try check(digest(a) == digest(b) && digest(a) != digest(c), "纸卷复现 · " + roll.rawValue)
            try save(c.master, roll.rawValue + "-changed")
            try save(a.master, roll.rawValue + "-master")
        }
        var many = s
        many.tools = (0..<20).map { Tool("工具 🐾 \(20-$0) A long name with letters", 0.001, 1_000_000) }
        many.hours[1] = .missing(L10n.text("尚未入账", "Billing pending"))
        for (name, body) in [
            ("twenty", Content.daily(many, mark)), ("loading", .loading),
            ("error", .error(L10n.text("演示读取失败", "Demo read failed"))),
        ] {
            let p = Paper(body)
            try save(
                preview(p, Head(main: name == "error" ? .retry : (name == "loading" ? .loading : .reprint))),
                name)
        }
        try save(Paper(.daily(s, mark), []).photo(), "minimal")
        for (name, amount) in [("tiny", Decimal(1) / 1000), ("million", 1_000_000)] {
            var sample = s
            sample.day = amount
            sample.month = amount
            sample.tools = [Tool("星光快印 🌠 Star Printers Limited", amount, amount)]
            try save(Paper(.daily(sample, mark), Item.all).photo(), name)
        }
        var sparse = s
        sparse.tools = []
        sparse.hours = Array(repeating: .missing(L10n.text("暂无数据", "No data")), count: 24)
        try save(Paper(.daily(sparse, mark), Item.normal).photo(), "empty")
        for image in [photo, trip, all.photo()] {
            let bitmap = NSBitmapImageRep(cgImage: image)
            try check(
                bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0
                    && bitmap.colorAt(x: image.width / 2, y: image.height / 2)?.alphaComponent == 1,
                "透明边界和不透明纸心")
        }
        if let out = argument("--media-dir") {
            let root = URL(fileURLWithPath: out, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try png(overview(first, all, taxi))!.write(to: root.appendingPathComponent("Token-Receipt.png"))
            if !args.contains("--still") { try await movie(first, taxi, root, dir) }
        }
    } catch {
        print("RENDER FAILED", error)
        exit(1)
    }
}
