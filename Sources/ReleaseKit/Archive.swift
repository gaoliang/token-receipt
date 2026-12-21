import Darwin
import Foundation
import Localizations

/// Parse both ZIP name records before running the system extractor. Release archives
/// use a single disk, ordinary files or directories, STORE or DEFLATE, and no ZIP64.
package enum Archive {
    package static func inspect(_ contents: Data, channel: Channel) throws {
        let invalid = ReleaseError(
            L10n.text(
                "压缩包格式、目录或大小不符合发行约定",
                "The archive format, paths or size do not match the release requirements."))
        guard contents.count >= 22, contents.count <= 16 * 1024 * 1024 else { throw invalid }
        let data = [UInt8](contents)
        func u16(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        let end = data.count - 22
        guard u32(end) == 0x0605_4b50, u32(end + 4) == 0, u16(end + 20) == 0,
            u16(end + 8) == u16(end + 10), (1...2048).contains(u16(end + 10))
        else { throw invalid }
        var offset = u32(end + 16)
        var total = 0
        var seen = Set<String>()
        guard offset + u32(end + 12) == end else { throw invalid }
        for _ in 0..<u16(end + 10) {
            guard offset + 46 <= end, u32(offset) == 0x0201_4b50 else { throw invalid }
            let length = u16(offset + 28)
            let local = u32(offset + 42)
            let mode = u16(offset + 40) & 0xf000
            let begin = offset + 46
            let finish = begin + length
            total += u32(offset + 24)
            guard total <= 128 * 1024 * 1024, length <= 512, length > 0, finish <= end, local + 30 <= offset,
                u32(local) == 0x0403_4b50,
                u16(offset + 8) & 1 == 0, [0, 8].contains(u16(offset + 10)),
                u16(local + 8) == u16(offset + 10),
                u16(local + 26) == length,
                local + 30 + length + u16(local + 28) + u32(offset + 20) <= u32(end + 16),
                data[begin..<finish].elementsEqual(data[(local + 30)..<(local + 30 + length)]),
                let name = String(bytes: data[begin..<finish], encoding: .ascii), !name.isEmpty
            else { throw invalid }
            let folder = name.hasSuffix("/")
            let key = folder ? String(name.dropLast()) : name
            guard mode == 0 || mode == (folder ? 0x4000 : 0x8000),
                key.range(of: "[^a-zA-Z0-9_./ -]", options: .regularExpression) == nil,
                !key.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
                    $0.isEmpty || $0 == "." || $0 == ".."
                }),
                seen.insert(key.lowercased()).inserted
            else { throw invalid }
            switch channel {
            case .universal:
                guard
                    key == "Token Receipt.app" || key.hasPrefix("Token Receipt.app/Contents/")
                        || key == "Token Receipt.app/Contents"
                else { throw invalid }
            case .source:
                let roots = [
                    "Package.swift", "Info.plist", "Release.json", "LICENSE", "Scripts/build-local.sh",
                    "Sources/TokenReceipt/Assets/Stock.png", "Sources/TokenReceipt/Assets/Help.txt",
                    "Sources/TokenReceipt/Assets/Help.en.txt",
                ]
                let file =
                    key.range(
                        of:
                            "^(Sources/(TokenReceipt|ReleaseKit|ReceiptCore|Thermal|Localizations)|Tests/ReceiptCoreTests)/([a-zA-Z]+/)*[a-zA-Z0-9_-]+\\.(swift|c|h)$",
                        options: .regularExpression) != nil
                guard !folder && (roots.contains(key) || file) else { throw invalid }
            }
            offset = finish + u16(offset + 30) + u16(offset + 32)
        }
        guard offset == end else { throw invalid }
    }

    package static func stage(
        _ data: Data, _ m: Manifest, _ channel: Channel, _ identity: Identity, in dir: URL,
        automaticSource: Bool = false
    ) throws -> URL {
        guard let asset = m.assets[channel.rawValue] else {
            throw ReleaseError(L10n.text("安装渠道不匹配", "The installation channel does not match."))
        }
        try asset.verify(data)
        try inspect(data, channel: channel)
        let zip = dir.appendingPathComponent("payload.zip")
        let source = dir.appendingPathComponent("unpacked")
        try data.write(to: zip, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: zip.path)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, source.path])
        try noLinks(source)
        if channel == .source {
            let config = try Identity.read(source.appendingPathComponent("Release.json"))
            guard identity.trusts(config), config.version == m.version, config.build == m.build else {
                throw ReleaseError(L10n.text("源码包身份错误", "The source archive identity is invalid."))
            }
            let script = source.appendingPathComponent("Scripts/build-local.sh")
            guard FileManager.default.isReadableFile(atPath: script.path) else {
                throw ReleaseError(L10n.text("源码缺少构建脚本", "The source archive is missing its build script."))
            }
            do {
                try run("/usr/bin/xcrun", ["--find", "swift"])
            } catch {
                throw ReleaseError(
                    L10n.text(
                        "编译源码需要带 Swift 5.9 或以上版本的 macOS 命令行工具。原安装已保留。",
                        "Building from source requires macOS Command Line Tools with Swift 5.9 or later. Your installation is unchanged."
                    ))
            }
            let mode = automaticSource ? "source-fallback" : "source-pinned"
            try run("/bin/bash", [script.path, mode, source.path], timeout: 600, home: dir)
        }
        let app = source.appendingPathComponent("Token Receipt.app")
        let info = try Installed.check(app, identity)
        guard info.0.version == m.version, info.0.build == m.build, info.1 == channel else {
            throw ReleaseError(L10n.text("应用版本或渠道不符", "The app version or channel does not match."))
        }
        return app
    }
}

func noLinks(_ root: URL) throws {
    let fm = FileManager.default
    let attrs = try fm.attributesOfItem(atPath: root.path)
    guard attrs[.type] as? FileAttributeType == .typeDirectory,
        let walker = fm.enumerator(
            at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
    else { throw ReleaseError(L10n.text("应用目录无效", "Invalid app folder.")) }
    for case let path as URL in walker {
        let v = try path.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
        guard v.isSymbolicLink == false, v.isRegularFile == true || v.isDirectory == true else {
            throw ReleaseError(L10n.text("安装内容包含链接或特殊文件", "The app contains links or special files."))
        }
    }
}
@discardableResult func run(
    _ program: String, _ args: [String], timeout: Double = 30, home: URL? = nil, capture: Bool = false
) throws -> String {
    let job = Process()
    let pipe = Pipe()
    job.executableURL = URL(fileURLWithPath: program)
    job.arguments = args
    job.environment = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": (home ?? FileManager.default.homeDirectoryForCurrentUser).path, "LANG": "en_US.UTF-8",
    ]
    if let home {
        job.currentDirectoryURL = home
        job.environment?["CFFIXED_USER_HOME"] = home.path
        job.environment?["TMPDIR"] = home.path + "/"
    }
    job.standardInput = FileHandle.nullDevice
    let output = capture ? pipe.fileHandleForWriting : FileHandle.nullDevice
    job.standardError = output
    job.standardOutput = output
    let done = DispatchSemaphore(value: 0)
    job.terminationHandler = { _ in done.signal() }
    try job.run()
    guard done.wait(timeout: .now() + timeout) == .success else {
        job.terminate()
        throw ReleaseError(L10n.text("操作超时，请稍后再试", "The operation timed out. Try again later."))
    }
    guard job.terminationStatus == 0 else {
        throw ReleaseError(
            URL(fileURLWithPath: program).lastPathComponent
                + L10n.text(" 失败，请检查安装环境与磁盘空间", " failed. Check the build tools and available disk space."))
    }
    if !capture { return "" }
    try pipe.fileHandleForWriting.close()
    return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}

package func privateDirectory(in root: URL) throws -> URL {
    let url = root.appendingPathComponent(".token-receipt-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
        at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return url
}
