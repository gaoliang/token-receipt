import Foundation

package enum X6Protocol {
    package static let dotWidth = 384
    package static let bytesPerLine = 48
    package static let dpi = 203
    package static let advertisedServiceUUIDs = ["AF30", "AE30"]
    package static let serviceUUID = "AE30"
    package static let writeCharacteristicUUID = "AE01"
    package static let notifyCharacteristicUUID = "AE02"
    package static let defaultTailFeedLines: UInt16 = 96
    package static let testFeedLines: UInt16 = 64
    package static let printSettleDelayMs = 5000
    package static let testFeedSettleDelayMs = 900
    package static let cancelDisconnectDelayMs = 180
    package static let minimumChunkSize = 20

    package enum Command: UInt8, Sendable {
        case feedPaper = 0xA1
        case drawBitmap = 0xA2
        case getDeviceState = 0xA3
        case setLattice = 0xA6
        case deviceStatusNotify = 0xAE
        case setEnergy = 0xAF
        case setSpeed = 0xBD
        case applyEnergy = 0xBE
    }

    package static let startLatticePayload: [UInt8] = [
        0xAA, 0x55, 0x17, 0x38, 0x44, 0x5F, 0x5F, 0x5F, 0x44, 0x38, 0x2C,
    ]
    package static let endLatticePayload: [UInt8] = [
        0xAA, 0x55, 0x17, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x17,
    ]

    package enum Density: String, CaseIterable, Codable, Sendable {
        case light
        case normal
        case dark

        package var title: String {
            switch self {
            case .light: return L10n.text("淡", "Light")
            case .normal: return L10n.text("标准", "Normal")
            case .dark: return L10n.text("浓", "Dark")
            }
        }

        package var speedDivisor: UInt8 {
            switch self {
            case .light: return 12
            case .normal: return 20
            case .dark: return 30
            }
        }

        package var energy: UInt16 {
            switch self {
            case .light: return 16000
            case .normal: return 26000
            case .dark: return 40000
            }
        }

        package var scanlineDelayMs: Int {
            switch self {
            case .light: return 16
            case .normal: return 24
            case .dark: return 32
            }
        }
    }

    package enum FlowNotification: Equatable, Sendable {
        case bufferFull
        case ready
    }

    private static let crc8Table: [UInt8] = (0..<256).map { index in
        var value = UInt8(index)
        for _ in 0..<8 {
            if value & 0x80 != 0 {
                value = (value << 1) ^ 0x07
            } else {
                value <<= 1
            }
        }
        return value
    }

    private static let bitReverseTable: [UInt8] = (0..<256).map { index in
        var src = UInt8(index)
        var dst: UInt8 = 0
        for _ in 0..<8 {
            dst = (dst << 1) | (src & 1)
            src >>= 1
        }
        return dst
    }

    package static func crc8(_ payload: some Collection<UInt8>) -> UInt8 {
        var crc: UInt8 = 0x00
        for byte in payload {
            crc = crc8Table[Int(crc ^ byte)]
        }
        return crc
    }

    package static func reverseBits(_ byte: UInt8) -> UInt8 {
        bitReverseTable[Int(byte)]
    }

    package static func frame(command: UInt8, payload: [UInt8], direction: UInt8 = 0x00) -> Data {
        precondition(payload.count <= Int(UInt16.max))
        let length = UInt16(payload.count)
        var bytes = [UInt8]()
        bytes.reserveCapacity(8 + payload.count)
        bytes.append(0x51)
        bytes.append(0x78)
        bytes.append(command)
        bytes.append(direction)
        bytes.append(UInt8(length & 0xFF))
        bytes.append(UInt8(length >> 8))
        bytes.append(contentsOf: payload)
        bytes.append(crc8(payload))
        bytes.append(0xFF)
        return Data(bytes)
    }

    package static func frame(command: Command, payload: [UInt8], direction: UInt8 = 0x00) -> Data {
        frame(command: command.rawValue, payload: payload, direction: direction)
    }

    package static func setSpeed(_ divisor: UInt8) -> Data {
        frame(command: .setSpeed, payload: [divisor])
    }

    package static func setEnergy(_ energy: UInt16) -> Data {
        frame(command: .setEnergy, payload: [UInt8(energy & 0xFF), UInt8(energy >> 8)])
    }

    package static func applyEnergy() -> Data {
        frame(command: .applyEnergy, payload: [0x01])
    }

    package static func startLattice() -> Data {
        frame(command: .setLattice, payload: startLatticePayload)
    }

    package static func endLattice() -> Data {
        frame(command: .setLattice, payload: endLatticePayload)
    }

    package static func getDeviceState() -> Data {
        frame(command: .getDeviceState, payload: [0x00])
    }

    package static func feedPaper(_ lines: UInt16 = defaultTailFeedLines) -> Data {
        frame(command: .feedPaper, payload: [UInt8(lines & 0xFF), UInt8(lines >> 8)])
    }

    package static func blankScanline() -> Data {
        frame(command: .drawBitmap, payload: [UInt8](repeating: 0, count: bytesPerLine))
    }

    package static func scanline(_ rowBytes: some Collection<UInt8>) -> Data {
        var payload = [UInt8](repeating: 0, count: bytesPerLine)
        var index = 0
        for byte in rowBytes {
            if index >= bytesPerLine { break }
            payload[index] = reverseBits(byte)
            index += 1
        }
        return frame(command: .drawBitmap, payload: payload)
    }

    package static func parseNotification(_ data: Data) -> FlowNotification? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8,
            bytes[0] == 0x51,
            bytes[1] == 0x78,
            bytes[2] == Command.deviceStatusNotify.rawValue,
            bytes[3] == 0x01 || bytes[3] == 0x00
        else { return nil }
        let length = Int(bytes[4]) | (Int(bytes[5]) << 8)
        let frameEnd = 8 + length
        guard bytes.count >= frameEnd, bytes[frameEnd - 1] == 0xFF else { return nil }
        let payload = bytes[6..<(6 + length)]
        guard crc8(payload) == bytes[6 + length] else { return nil }
        if payload.count == 1 {
            if payload[payload.startIndex] == 0x10 { return .bufferFull }
            if payload[payload.startIndex] == 0x00 { return .ready }
        }
        return nil
    }

    private static let knownPrefixes = [
        "x6h-", "x6h", "x6-", "sc05-", "sc05", "gb01", "gb02", "gb03", "gt01",
        "mx05", "mx06", "mx07", "mx08", "mx09", "mx10", "mx11",
        "pd01", "yt01", "sc03h", "mxtp",
    ]

    private static let genericKeywords = [
        "printer", "print", "thermal", "receipt", "pos-", "catprint",
        "funprint", "iprint", "tinyprint", "peripage", "phomemo", "niimbot",
    ]

    package static func matchScore(name: String?, serviceUUIDs: [String] = []) -> Int {
        let lower = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        var score = 0
        if !lower.isEmpty {
            if lower == "x6" || lower.contains("_zz00")
                || knownPrefixes.contains(where: { lower.hasPrefix($0) })
            {
                score = 100
            } else if genericKeywords.contains(where: { lower.contains($0) }) {
                score = 60
            }
        }
        let matchesService = serviceUUIDs.contains { raw in
            let upper = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return upper == "AF30" || upper == "AE30"
                || upper == "0000AF30-0000-1000-8000-00805F9B34FB"
                || upper == "0000AE30-0000-1000-8000-00805F9B34FB"
        }
        if matchesService {
            score = max(score, 95)
        }
        return score
    }

    package static func splitChunks(_ data: Data, maxWriteLength: Int) -> [Data] {
        guard !data.isEmpty else { return [] }
        let chunkSize = max(minimumChunkSize, maxWriteLength)
        if data.count <= chunkSize { return [data] }
        var chunks = [Data]()
        chunks.reserveCapacity((data.count + chunkSize - 1) / chunkSize)
        var offset = data.startIndex
        while offset < data.endIndex {
            let end = data.index(offset, offsetBy: chunkSize, limitedBy: data.endIndex) ?? data.endIndex
            chunks.append(Data(data[offset..<end]))
            offset = end
        }
        return chunks
    }
}

package struct ThermalBitmap: Equatable, Sendable {
    package let width: Int
    package let height: Int
    package let rows: [Data]

    package init(width: Int = X6Protocol.dotWidth, rows: [Data]) {
        self.width = width
        self.height = rows.count
        self.rows = rows
    }

    package static func fromGrayscale(
        _ pixels: [UInt8],
        width: Int,
        height: Int,
        trimTrailingBlank: Bool = true,
        bottomPadding: Int = 12
    ) -> ThermalBitmap {
        guard width > 0, height > 0, pixels.count >= width * height else {
            return ThermalBitmap(width: X6Protocol.dotWidth, rows: [])
        }
        var luminance = [Float](repeating: 0, count: width * height)
        for i in 0..<(width * height) {
            luminance[i] = Float(pixels[i])
        }
        let maxDots = min(width, X6Protocol.dotWidth)
        var encodedRows = [Data]()
        encodedRows.reserveCapacity(height)

        for y in 0..<height {
            var row = [UInt8](repeating: 0, count: X6Protocol.bytesPerLine)
            let rowOffset = y * width
            for x in 0..<width {
                let idx = rowOffset + x
                let original = pixels[idx]
                let isBlack: Bool
                if original <= 76 {
                    isBlack = true
                } else if original >= 242 {
                    isBlack = false
                } else {
                    let value = min(Float(255), max(Float(0), luminance[idx]))
                    isBlack = value < 128
                    let quantized: Float = isBlack ? 0 : 255
                    let err = (value - quantized) / 8.0
                    if x + 1 < width { luminance[idx + 1] += err }
                    if x + 2 < width { luminance[idx + 2] += err }
                    if y + 1 < height {
                        let nextRow = idx + width
                        if x > 0 { luminance[nextRow - 1] += err }
                        luminance[nextRow] += err
                        if x + 1 < width { luminance[nextRow + 1] += err }
                    }
                    if y + 2 < height {
                        luminance[idx + width * 2] += err
                    }
                }
                if isBlack && x < maxDots {
                    row[x >> 3] |= UInt8(0x80 >> (x & 7))
                }
            }
            encodedRows.append(Data(row))
        }

        if trimTrailingBlank {
            guard let lastNonBlank = encodedRows.lastIndex(where: { $0.contains(where: { $0 != 0 }) }) else {
                return ThermalBitmap(width: X6Protocol.dotWidth, rows: [])
            }
            encodedRows = Array(encodedRows[0...lastNonBlank])
            let pad = max(0, bottomPadding)
            if pad > 0 {
                let blank = Data(repeating: 0, count: X6Protocol.bytesPerLine)
                encodedRows.append(contentsOf: repeatElement(blank, count: pad))
            }
        }
        return ThermalBitmap(width: X6Protocol.dotWidth, rows: encodedRows)
    }
}

package struct X6PrintJob: Sendable {
    package let density: X6Protocol.Density
    package let setupFrames: [Data]
    package let scanlineFrames: [Data]
    package let finishFrames: [Data]
    package let scanlineDelayMs: Int
    package let settleDelayMs: Int

    package var totalScanlines: Int { scanlineFrames.count }

    package init(
        density: X6Protocol.Density,
        setupFrames: [Data],
        scanlineFrames: [Data],
        finishFrames: [Data],
        scanlineDelayMs: Int,
        settleDelayMs: Int
    ) {
        self.density = density
        self.setupFrames = setupFrames
        self.scanlineFrames = scanlineFrames
        self.finishFrames = finishFrames
        self.scanlineDelayMs = scanlineDelayMs
        self.settleDelayMs = settleDelayMs
    }

    package static func printBitmap(
        _ bitmap: ThermalBitmap,
        density: X6Protocol.Density = .normal,
        tailFeedLines: UInt16 = X6Protocol.defaultTailFeedLines
    ) -> X6PrintJob {
        let setup = [
            X6Protocol.endLattice(),
            X6Protocol.getDeviceState(),
            X6Protocol.setSpeed(density.speedDivisor),
            X6Protocol.setEnergy(density.energy),
            X6Protocol.applyEnergy(),
            X6Protocol.startLattice(),
        ]
        var scanlines = [Data]()
        scanlines.reserveCapacity(bitmap.rows.count + 1)
        scanlines.append(X6Protocol.blankScanline())
        for row in bitmap.rows {
            scanlines.append(X6Protocol.scanline(row))
        }
        let finish = [
            X6Protocol.endLattice(),
            X6Protocol.feedPaper(tailFeedLines),
        ]
        return X6PrintJob(
            density: density,
            setupFrames: setup,
            scanlineFrames: scanlines,
            finishFrames: finish,
            scanlineDelayMs: density.scanlineDelayMs,
            settleDelayMs: X6Protocol.printSettleDelayMs
        )
    }

    package static func testFeed(
        lines: UInt16 = X6Protocol.testFeedLines,
        density: X6Protocol.Density = .normal
    ) -> X6PrintJob {
        X6PrintJob(
            density: density,
            setupFrames: [
                X6Protocol.endLattice(),
                X6Protocol.getDeviceState(),
                X6Protocol.setSpeed(density.speedDivisor),
            ],
            scanlineFrames: [],
            finishFrames: [X6Protocol.feedPaper(lines)],
            scanlineDelayMs: density.scanlineDelayMs,
            settleDelayMs: X6Protocol.testFeedSettleDelayMs
        )
    }
}
