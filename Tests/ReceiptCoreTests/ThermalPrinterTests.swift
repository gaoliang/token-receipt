import Foundation
import Testing

@testable import ReceiptCore

@Test func crc8MatchesKnownVectors() {
    #expect(X6Protocol.crc8([0x35]) == 0x8B)
    #expect(X6Protocol.crc8([0x10]) == 0x70)
    #expect(X6Protocol.crc8([0x00]) == 0x00)
    #expect(X6Protocol.crc8([0x40, 0x01]) == 0x5C)
    #expect(X6Protocol.crc8([]) == 0x00)
}

@Test func commandFramesFollowX6Structure() {
    let speed = [UInt8](X6Protocol.setSpeed(20))
    #expect(speed == [0x51, 0x78, 0xBD, 0x00, 0x01, 0x00, 20, X6Protocol.crc8([20]), 0xFF])

    let energy = [UInt8](X6Protocol.setEnergy(26000))
    let lo = UInt8(26000 & 0xFF)
    let hi = UInt8(26000 >> 8)
    #expect(energy == [0x51, 0x78, 0xAF, 0x00, 0x02, 0x00, lo, hi, X6Protocol.crc8([lo, hi]), 0xFF])

    let apply = [UInt8](X6Protocol.applyEnergy())
    #expect(apply == [0x51, 0x78, 0xBE, 0x00, 0x01, 0x00, 0x01, X6Protocol.crc8([0x01]), 0xFF])

    let state = [UInt8](X6Protocol.getDeviceState())
    #expect(state == [0x51, 0x78, 0xA3, 0x00, 0x01, 0x00, 0x00, 0x00, 0xFF])

    let start = [UInt8](X6Protocol.startLattice())
    #expect(start.prefix(6).elementsEqual([0x51, 0x78, 0xA6, 0x00, 0x0B, 0x00]))
    #expect(start.dropFirst(6).prefix(11).elementsEqual(X6Protocol.startLatticePayload))
    #expect(start.last == 0xFF)

    let end = [UInt8](X6Protocol.endLattice())
    #expect(end.prefix(6).elementsEqual([0x51, 0x78, 0xA6, 0x00, 0x0B, 0x00]))
    #expect(end.dropFirst(6).prefix(11).elementsEqual(X6Protocol.endLatticePayload))
    #expect(end.last == 0xFF)

    let feed = [UInt8](X6Protocol.feedPaper(96))
    #expect(feed == [0x51, 0x78, 0xA1, 0x00, 0x02, 0x00, 96, 0, X6Protocol.crc8([96, 0]), 0xFF])
}

@Test func scanlineReversesBitsAndPadsTo48Bytes() {
    #expect(X6Protocol.reverseBits(0b1000_0000) == 0b0000_0001)
    #expect(X6Protocol.reverseBits(0b1011_0010) == 0b0100_1101)
    #expect(X6Protocol.reverseBits(0x00) == 0x00)
    #expect(X6Protocol.reverseBits(0xFF) == 0xFF)

    let shortRow: [UInt8] = [0x80, 0xC0, 0x05]
    let encoded = [UInt8](X6Protocol.scanline(shortRow))
    #expect(encoded.count == 56)
    #expect(encoded.prefix(6).elementsEqual([0x51, 0x78, 0xA2, 0x00, 48, 0]))
    #expect(encoded[6] == 0x01)
    #expect(encoded[7] == 0x03)
    #expect(encoded[8] == 0xA0)
    #expect(encoded[9..<54].allSatisfy { $0 == 0 })
    #expect(encoded[54] == X6Protocol.crc8(encoded[6..<54]))
    #expect(encoded[55] == 0xFF)

    let blank = [UInt8](X6Protocol.blankScanline())
    #expect(blank.count == 56)
    #expect(blank[6..<54].allSatisfy { $0 == 0 })
    #expect(blank[54] == 0x00)
    #expect(blank[55] == 0xFF)

    let oversized = [UInt8](repeating: 0x80, count: 60)
    let clamped = [UInt8](X6Protocol.scanline(oversized))
    #expect(clamped.count == 56)
    #expect(clamped[6..<54].allSatisfy { $0 == 0x01 })
}

@Test func flowControlNotificationParsing() {
    let full = X6Protocol.frame(command: .deviceStatusNotify, payload: [0x10], direction: 0x01)
    #expect(X6Protocol.parseNotification(full) == .bufferFull)

    let ready = X6Protocol.frame(command: .deviceStatusNotify, payload: [0x00], direction: 0x01)
    #expect(X6Protocol.parseNotification(ready) == .ready)

    let hostDirReady = X6Protocol.frame(command: .deviceStatusNotify, payload: [0x00], direction: 0x00)
    #expect(X6Protocol.parseNotification(hostDirReady) == .ready)

    var badCRC = [UInt8](full)
    badCRC[badCRC.count - 2] ^= 0xFF
    #expect(X6Protocol.parseNotification(Data(badCRC)) == nil)

    let wrongCmd = X6Protocol.frame(command: .getDeviceState, payload: [0x10], direction: 0x01)
    #expect(X6Protocol.parseNotification(wrongCmd) == nil)

    let unknownPayload = X6Protocol.frame(command: .deviceStatusNotify, payload: [0x42], direction: 0x01)
    #expect(X6Protocol.parseNotification(unknownPayload) == nil)

    #expect(X6Protocol.parseNotification(Data([0x51, 0x78])) == nil)
}

@Test func deviceMatchScoring() {
    for name in [
        "X6h-D371", "X6-001", "x6", "SC05-1234", "GB01", "GB02", "GB03", "GT01",
        "MX05", "MX06", "MX07", "MX08", "MX09", "MX10", "MX11", "PD01", "YT01",
        "SC03H", "MXTP-01", "FOO_ZZ00",
    ] {
        #expect(X6Protocol.matchScore(name: name) == 100, "\(name)")
    }

    #expect(X6Protocol.matchScore(name: "Unknown", serviceUUIDs: ["AF30"]) == 95)
    #expect(X6Protocol.matchScore(name: "Unknown", serviceUUIDs: ["ae30"]) == 95)
    #expect(
        X6Protocol.matchScore(
            name: nil, serviceUUIDs: ["0000AE30-0000-1000-8000-00805F9B34FB"]) == 95)
    #expect(X6Protocol.matchScore(name: "X6h-D371", serviceUUIDs: ["AE30"]) == 100)

    #expect(X6Protocol.matchScore(name: "Thermal Printer 58") == 60)
    #expect(X6Protocol.matchScore(name: "POS-58") == 60)

    #expect(X6Protocol.matchScore(name: "Mac mini") == 0)
    #expect(X6Protocol.matchScore(name: "HomePod mini") == 0)
    #expect(X6Protocol.matchScore(name: "AirPods Pro") == 0)
    #expect(X6Protocol.matchScore(name: nil, serviceUUIDs: ["180F"]) == 0)
}

@Test func densityPresetsAndBilingualTitles() {
    let previous = L10n.language
    defer { L10n.language = previous }

    #expect(X6Protocol.Density.light.speedDivisor == 12)
    #expect(X6Protocol.Density.light.energy == 16000)
    #expect(X6Protocol.Density.light.scanlineDelayMs == 16)

    #expect(X6Protocol.Density.normal.speedDivisor == 20)
    #expect(X6Protocol.Density.normal.energy == 26000)
    #expect(X6Protocol.Density.normal.scanlineDelayMs == 24)

    #expect(X6Protocol.Density.dark.speedDivisor == 30)
    #expect(X6Protocol.Density.dark.energy == 40000)
    #expect(X6Protocol.Density.dark.scanlineDelayMs == 32)

    L10n.language = .simplifiedChinese
    #expect(X6Protocol.Density.light.title == "淡")
    #expect(X6Protocol.Density.normal.title == "标准")
    #expect(X6Protocol.Density.dark.title == "浓")

    L10n.language = .english
    #expect(X6Protocol.Density.light.title == "Light")
    #expect(X6Protocol.Density.normal.title == "Normal")
    #expect(X6Protocol.Density.dark.title == "Dark")
}

@Test func hybridAtkinsonDitheringAndTrimming() {
    let width = 16
    let allWhite = [UInt8](repeating: 255, count: width * 8)
    let emptyBitmap = ThermalBitmap.fromGrayscale(allWhite, width: width, height: 8)
    #expect(emptyBitmap.height == 0 && emptyBitmap.rows.isEmpty)

    // Near-white (242) stays completely white, dark (76) stays crisp black without error bleed.
    var sharp = [UInt8](repeating: 242, count: width * 4)
    sharp[0] = 76
    sharp[1] = 242
    let sharpBitmap = ThermalBitmap.fromGrayscale(
        sharp, width: width, height: 4, trimTrailingBlank: false)
    #expect(sharpBitmap.height == 4)
    #expect(sharpBitmap.rows[0][0] == 0x80)
    #expect(sharpBitmap.rows[0][1] == 0x00)
    #expect(sharpBitmap.rows[1].allSatisfy { $0 == 0 })

    // Mid-tone gray (128) produces mixed black/white dots via Atkinson diffusion.
    let gray = [UInt8](repeating: 128, count: 64 * 12)
    let grayBitmap = ThermalBitmap.fromGrayscale(
        gray, width: 64, height: 12, trimTrailingBlank: false)
    let blackPixels = grayBitmap.rows.reduce(0) { total, row in
        total + row.reduce(0) { $0 + $1.nonzeroBitCount }
    }
    #expect(blackPixels > 0 && blackPixels < 64 * 12)

    // Trimming removes trailing blank lines and appends requested bottom padding.
    var padded = [UInt8](repeating: 255, count: width * 30)
    padded[width * 4] = 0
    let trimmed = ThermalBitmap.fromGrayscale(
        padded, width: width, height: 30, trimTrailingBlank: true, bottomPadding: 12)
    #expect(trimmed.height == 17)
    #expect(trimmed.rows[4][0] == 0x80)
    #expect(trimmed.rows[5..<17].allSatisfy { $0.allSatisfy { $0 == 0 } })
}

@Test func printJobSequenceAndChunkSplitting() {
    let bitmap = ThermalBitmap(rows: [
        Data(repeating: 0xAA, count: X6Protocol.bytesPerLine),
        Data(repeating: 0x55, count: X6Protocol.bytesPerLine),
    ])
    let job = X6PrintJob.printBitmap(bitmap, density: .dark)
    #expect(
        job.setupFrames == [
            X6Protocol.endLattice(),
            X6Protocol.getDeviceState(),
            X6Protocol.setSpeed(30),
            X6Protocol.setEnergy(40000),
            X6Protocol.applyEnergy(),
            X6Protocol.startLattice(),
        ])
    #expect(job.scanlineFrames.count == 3)
    #expect(job.scanlineFrames[0] == X6Protocol.blankScanline())
    #expect(job.scanlineFrames[1] == X6Protocol.scanline(bitmap.rows[0]))
    #expect(job.scanlineFrames[2] == X6Protocol.scanline(bitmap.rows[1]))
    #expect(job.finishFrames == [X6Protocol.endLattice(), X6Protocol.feedPaper(96)])
    #expect(job.scanlineDelayMs == 32)
    #expect(job.settleDelayMs == 5000)

    let feed = X6PrintJob.testFeed()
    #expect(feed.scanlineFrames.isEmpty)
    #expect(feed.finishFrames == [X6Protocol.feedPaper(64)])
    #expect(feed.settleDelayMs == 900)

    let sample = Data(0..<55)
    let chunks20 = X6Protocol.splitChunks(sample, maxWriteLength: 5)
    #expect(chunks20.map(\.count) == [20, 20, 15])
    #expect(chunks20.reduce(Data(), +) == sample)
    let chunks24 = X6Protocol.splitChunks(sample, maxWriteLength: 24)
    #expect(chunks24.map(\.count) == [24, 24, 7])
    #expect(X6Protocol.splitChunks(Data(), maxWriteLength: 20).isEmpty)
}
