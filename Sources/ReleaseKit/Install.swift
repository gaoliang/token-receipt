import Darwin
import Foundation
import Localizations

package enum Installed {
    /// Only the source command embedded in 0.0.1 and 0.0.2 writes this marker.
    package static func isLegacySource(_ app: URL) -> Bool {
        let marker = app.appendingPathComponent("Contents/Resources/LegacySource.txt")
        return (try? Data(contentsOf: marker)) == Data("1\n".utf8)
    }

    package static func usesAutomaticSource(_ app: URL) -> Bool {
        let marker = app.appendingPathComponent("Contents/Resources/AutomaticSource.txt")
        return isLegacySource(app) || (try? Data(contentsOf: marker)) == Data("1\n".utf8)
    }

    static func architectures(_ file: URL) throws -> Set<UInt32> {
        let bytes = [UInt8](try Data(contentsOf: file, options: .mappedIfSafe).prefix(4096))
        guard bytes.count >= 32 else {
            throw ReleaseError(L10n.text("缺少 Mach-O 头", "Missing Mach-O header."))
        }
        func word(_ i: Int) -> UInt32 { bytes[i..<i + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } }
        if word(0) == 0xcffa_edfe { return [word(4).byteSwapped] }
        guard word(0) == 0xcafe_babe, word(4) == 2 else {
            throw ReleaseError(L10n.text("通用架构无效", "The universal binary is invalid."))
        }
        return [word(8), word(28)]
    }

    package static func check(_ app: URL, _ trusted: Identity) throws -> (Identity, Channel) {
        try noLinks(app)
        let files = app.appendingPathComponent("Contents")
        let resources = files.appendingPathComponent("Resources")
        let info = try Identity.read(resources.appendingPathComponent("Release.json"))
        let key = try String(contentsOf: resources.appendingPathComponent("UpdateKey.txt"), encoding: .utf8)
        let raw = try Data(contentsOf: files.appendingPathComponent("Info.plist"))
        let binary = files.appendingPathComponent("MacOS/TokenReceipt")
        guard trusted.trusts(info), key == info.publicKey + "\n",
            let plist = try PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any],
            plist["CFBundleIdentifier"] as? String == trusted.bundleID,
            plist["CFBundlePackageType"] as? String == "APPL",
            plist["CFBundleExecutable"] as? String == "TokenReceipt",
            plist["CFBundleShortVersionString"] as? String == info.version,
            plist["CFBundleVersion"] as? String == String(info.build),
            plist["LSMinimumSystemVersion"] as? String == info.minimumOS,
            FileManager.default.isExecutableFile(atPath: binary.path)
        else {
            throw ReleaseError(
                L10n.text("应用身份、更新公钥或可执行文件不符", "The app identity, update key or executable does not match."))
        }
        let marker = resources.appendingPathComponent("SourceBuild.txt")
        let source = FileManager.default.fileExists(atPath: marker.path)
        let arch = try architectures(binary)
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--all-architectures", app.path])
        if source {
            #if arch(arm64)
                let cpu: UInt32 = 0x0100_000c
            #else
                let cpu: UInt32 = 0x0100_0007
            #endif
            guard arch.contains(cpu), try Data(contentsOf: marker) == Data("1\n".utf8) else {
                throw ReleaseError(
                    L10n.text("源码标记或架构不符", "The source build marker or architecture does not match."))
            }
        } else {
            guard arch == [0x0100_000c, 0x0100_0007] else {
                throw ReleaseError(L10n.text("缺少通用架构", "Both CPU architectures are required."))
            }
            try verifyUniversal(app, teamID: trusted.teamID)
        }
        return (info, source ? .source : .universal)
    }

    private static func verifyUniversal(_ app: URL, teamID: String) throws {
        // Ed25519 authenticates the ZIP before extraction. Check both code
        // seals separately. A pinned Developer ID never falls back to ad hoc.
        if teamID.isEmpty {
            for cpu in ["arm64", "x86_64"] {
                let report = try run("/usr/bin/codesign", ["-dvv", "--arch", cpu, app.path], capture: true)
                let lines = report.split(separator: "\n")
                guard lines.contains("Signature=adhoc"), lines.contains("TeamIdentifier=not set") else {
                    throw ReleaseError(L10n.text("本地签名不符", "Unexpected ad-hoc signature."))
                }
            }
        } else {
            let detail = try run("/usr/bin/codesign", ["-dv", "--verbose=4", app.path], capture: true)
            guard
                detail.contains("TeamIdentifier=" + teamID + "\n"),
                detail.contains("Authority=Developer ID Application:")
            else {
                throw ReleaseError(
                    L10n.text(
                        "开发者签名或通用架构不符", "The developer signature or universal architecture does not match."))
            }
            try run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
        }
    }
}

/// The old app remains running while the new menu item starts. Its only
/// acknowledgment is a single byte on a pipe owned by this launch.
package func handoff(_ executable: URL, arguments: [String] = ["--handoff"], timeout: Double = 10) throws {
    let child = Process()
    let pipe = Pipe()
    child.executableURL = executable
    child.arguments = arguments
    child.standardOutput = pipe
    child.standardInput = FileHandle.nullDevice
    child.standardError = FileHandle.nullDevice
    try child.run()
    var descriptor = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
    let signal = poll(&descriptor, 1, Int32(timeout * 1000))
    let ok = signal > 0 && pipe.fileHandleForReading.readData(ofLength: 1) == Data([0x52])
    if ok { Thread.sleep(forTimeInterval: 0.25) }
    if !ok || !child.isRunning {
        if child.isRunning { child.terminate() }
        throw ReleaseError(L10n.text("新版本未能启动", "The new version could not start."))
    }
}

private func inode(_ url: URL) throws -> ino_t? {
    var entry = stat()
    if lstat(url.path, &entry) != 0 {
        if errno == ENOENT { return nil }
        throw ReleaseError(L10n.text("无法读取安装目录", "Unable to read the installation folder."))
    }
    guard entry.st_mode & S_IFMT == S_IFDIR else {
        throw ReleaseError(L10n.text("拒绝替换链接或非目录", "The installation path is a link or is not a folder."))
    }
    return entry.st_ino
}

/// A private, same-volume transaction. The verification closure runs before
/// copying, after copying and under the lock immediately before exchange.
package enum Installer {
    package static func replace(
        _ candidate: URL, _ target: URL, _ identity: Identity, allowSwitch: Bool = false,
        launch: ((URL) throws -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        let root = target.deletingLastPathComponent()
        guard target.lastPathComponent == "Token Receipt.app", try inode(root) != nil,
            fm.isWritableFile(atPath: root.path),
            let disk = try fm.attributesOfFileSystem(forPath: root.path)[.systemFreeSize] as? NSNumber,
            disk.int64Value > 64 * 1024 * 1024
        else {
            throw ReleaseError(
                L10n.text("应用目录不可写或磁盘空间不足", "The Applications folder is not writable or disk space is low."))
        }
        let lock = open(
            root.appendingPathComponent(".token-receipt.lock").path,
            O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else {
            throw ReleaseError(L10n.text("无法锁定安装目录", "Unable to lock the installation folder."))
        }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            throw ReleaseError(L10n.text("已有安装正在进行", "Another installation is in progress."))
        }
        let current = try inode(target)
        let (next, nextChannel) = try Installed.check(candidate, identity)
        var previous = ""
        if current != nil {
            let (old, channel) = try Installed.check(target, identity)
            previous = old.version
            let pinningSource =
                channel == .source && nextChannel == .source
                && Installed.usesAutomaticSource(target) && !Installed.usesAutomaticSource(candidate)
            let switching = allowSwitch && (channel != nextChannel || pinningSource)
            guard channel == nextChannel || switching,
                (Version(next.version)! > Version(old.version)! && next.build > old.build)
                    || (switching && old.version == next.version && old.build == next.build)
            else {
                throw ReleaseError(
                    L10n.text(
                        "拒绝降级、重复安装或隐式更改渠道",
                        "Downgrades, duplicate installs and implicit channel changes are disabled."))
            }
        }
        let stage = try privateDirectory(in: root)
        let backup = stage.appendingPathComponent(target.lastPathComponent)
        let marker = stage.appendingPathComponent("owner")
        let token = Data((UUID().uuidString + "\n" + previous).utf8)
        try token.write(to: marker, options: .withoutOverwriting)
        var retain = false
        defer { if !retain && (try? Data(contentsOf: marker)) == token { try? fm.removeItem(at: stage) } }
        try fm.copyItem(at: candidate, to: backup)
        let verified = try Installed.check(backup, identity)
        guard verified.0.version == next.version, verified.0.build == next.build, verified.1 == nextChannel,
            try inode(target) == current, try Data(contentsOf: marker) == token
        else { throw ReleaseError(L10n.text("安装内容已变化", "The installation contents have changed.")) }
        if current != nil {
            guard try Installed.check(target, identity).0.version == previous else {
                throw ReleaseError(L10n.text("当前版本已改变", "The installed version has changed."))
            }
        }
        let newID = try inode(backup)
        guard renamex_np(backup.path, target.path, UInt32(current == nil ? RENAME_EXCL : RENAME_SWAP)) == 0
        else {
            throw ReleaseError(
                L10n.text(
                    "卷不支持原子替换，保留当前版本",
                    "This volume does not support atomic replacement. The current version was kept."))
        }
        do { try launch?(target.appendingPathComponent("Contents/MacOS/TokenReceipt")) } catch {
            retain = true
            guard (try? Data(contentsOf: marker)) == token, (try? inode(target)) == newID,
                (try? inode(backup)) == current,
                renamex_np(target.path, backup.path, UInt32(current == nil ? RENAME_EXCL : RENAME_SWAP)) == 0
            else {
                throw ReleaseError(L10n.text("回滚失败，保留备份 ", "Rollback failed. The backup is at ") + stage.path)
            }
            retain = false
            throw ReleaseError(
                L10n.text("启动失败，安装已回滚", "Startup failed. The previous installation was restored."),
                reason: .launchRolledBack)
        }
    }
}
