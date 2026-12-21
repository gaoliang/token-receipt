import CryptoKit
import Foundation
import Testing

@testable import ReleaseKit

@Test func strictVersions() throws {
    #expect(Version("1.10.0")! > Version("1.9.9")!)
    for s in ["+1.0.0", "01.0.0", "1.0", "1.0.0.0", "1.0.0-alpha", "2147483648.0.0"] {
        #expect(Version(s) == nil)
    }
    #expect(!PublicTransport.allowed(URL(string: "https://github.com.evil.example/")!))
    #expect(!PublicTransport.allowed(URL(string: "https://registry.npmjs.org/x")!, hop: 1))
    #expect(!PublicTransport.allowed(URL(string: "https://release-assets.githubusercontent.com/a")!, hop: 4))
    #expect(
        PublicTransport.allowed(URL(string: "https://release-assets.githubusercontent.com/a?test")!, hop: 1))
}

private struct LocalRelease: ReleaseTransport {
    let folder: URL
    let config: Identity

    func data(_ url: URL, limit: Int) async throws -> Data {
        if url.host == "registry.npmjs.org" {
            return try JSONSerialization.data(withJSONObject: [
                "name": config.package, "version": config.version,
            ])
        }
        let data = try Data(contentsOf: folder.appendingPathComponent(url.lastPathComponent))
        guard data.count <= limit else { throw ReleaseError("超限") }
        return data
    }
}

private struct Lookup: ReleaseTransport {
    let registry: String?
    let github: String

    func data(_ url: URL, limit: Int) async throws -> Data {
        switch url.host {
        case "registry.npmjs.org":
            guard let registry else { throw RegistryError.packageNotFound }
            return Data(registry.utf8)
        case "api.github.com":
            guard url.path.hasSuffix("/releases/latest") else { throw URLError(.badURL) }
            return Data(github.utf8)
        default: throw URLError(.unsupportedURL)
        }
    }
}

@Test func githubDiscoveryOnlyForUnpublishedPackages() async throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let config = try Identity.read(root.appendingPathComponent("Release.json"))
    let stable = #"{"tag_name":"v1.2.3","draft":false,"prerelease":false}"#
    let npm = #"{"name":"\#(config.package)","version":"1.2.1"}"#
    let published = ReleaseClient(config, Lookup(registry: npm, github: stable))
    #expect(try await published.publishedVersion() == Version("1.2.1"))
    let pending = ReleaseClient(config, Lookup(registry: nil, github: stable))
    #expect(try await pending.publishedVersion() == Version("1.2.3"))
    let invalid = ReleaseClient(
        config, Lookup(registry: #"{"name":"other","version":"1.2.1"}"#, github: stable))
    await #expect(throws: ReleaseError.self) { try await invalid.publishedVersion() }
    for rejected in [
        #"{"tag_name":"v1.2.3","draft":true,"prerelease":false}"#,
        #"{"tag_name":"v1.2.3","draft":false,"prerelease":true}"#,
        #"{"tag_name":"v1.2.3/other","draft":false,"prerelease":false}"#,
    ] {
        let client = ReleaseClient(config, Lookup(registry: nil, github: rejected))
        await #expect(throws: ReleaseError.self) { try await client.publishedVersion() }
    }
}

/// A network check run after publication, never during an ordinary test run.
@Test(.enabled(if: ProcessInfo.processInfo.environment["RECEIPT_PUBLIC_PREVIOUS"] != nil))
func publicUpgrade() async throws {
    let env = ProcessInfo.processInfo.environment
    let previous = URL(fileURLWithPath: try #require(env["RECEIPT_PUBLIC_PREVIOUS"]))
    let release = URL(fileURLWithPath: try #require(env["RECEIPT_FIXTURES"]))
    let installed = try Identity.read(previous)
    let expected = try Identity.read(release.appendingPathComponent("fixture.json"))
    let client = ReleaseClient(installed)
    let found = try await client.latest(.source)
    let manifest = try #require(found)
    #expect(manifest.version == expected.version && manifest.build == expected.build)
    let asset = try #require(manifest.assets["source"])
    let remote = try await client.download(manifest, .source)
    let local = try Data(contentsOf: release.appendingPathComponent(asset.name))
    #expect(remote == local)
    #expect(try await ReleaseClient(expected).latest(.source) == nil)
}

@Test func handoffSignals() throws {
    let shell = URL(fileURLWithPath: "/bin/sh")
    try handoff(shell, arguments: ["-c", "printf R; exec /bin/sleep 0.5"])
    for script in ["printf X", "exit 1", "printf R; exit 0", "exec /bin/sleep 1"] {
        #expect(throws: ReleaseError.self) { try handoff(shell, arguments: ["-c", script], timeout: 0.15) }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["RECEIPT_FIXTURES"] != nil))
func localRelease() async throws {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try #require(env["RECEIPT_FIXTURES"]))
    let info = root.appendingPathComponent("fixture.json")
    let config = try Identity.read(info)
    let fm = FileManager.default
    let scratch = try privateDirectory(in: fm.temporaryDirectory)
    defer { try? fm.removeItem(at: scratch) }
    let release = LocalRelease(folder: root, config: config)
    let current = ReleaseClient(config, release)
    #expect(try await current.latest(.source) == nil)
    let manifest = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
    let sig = try Data(contentsOf: root.appendingPathComponent("manifest.json.sig"))
    let published = try Manifest.verify(
        manifest, sig, identity: config, expected: config.version, upgrade: false)
    #expect(throws: ReleaseError.self) {
        try Manifest.verify(
            manifest + Data([10]), sig, identity: config, expected: config.version, upgrade: false)
    }
    #expect(throws: ReleaseError.self) {
        try Manifest.verify(manifest, sig, identity: config, expected: config.version)
    }
    let bytes = try await current.download(published, .source)
    var modified = bytes
    modified[80] ^= 1
    #expect(throws: ReleaseError.self) { try published.assets["source"]!.verify(modified) }
    try Archive.inspect(bytes, channel: .source)
    #expect(throws: ReleaseError.self) { try Archive.inspect(bytes, channel: .universal) }

    // The first build has no legal predecessor. Exercise the first installation
    // and duplicate rejection without inventing an invalid build number.
    if config.build == 1 || config.version == "0.0.0" {
        guard env["RECEIPT_INSTALL_TEST"] == "1" else { return }
        let candidate = try Archive.stage(bytes, published, .source, config, in: scratch)
        let target = scratch.appendingPathComponent("Token Receipt.app")
        try Installer.replace(candidate, target, config)
        #expect(try Installed.check(target, config).0.version == config.version)
        #expect(throws: ReleaseError.self) { try Installer.replace(candidate, target, config) }
        return
    }
    var prior = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: info)) as? [String: Any])
    var components = try #require(Version(config.version)).components
    let index = try #require(components.lastIndex { $0 > 0 })
    components[index] -= 1
    prior["version"] = components.map(String.init).joined(separator: ".")
    prior["build"] = config.build - 1
    let oldData = try JSONSerialization.data(withJSONObject: prior)
    let old = try JSONDecoder().decode(Identity.self, from: oldData)
    let client = ReleaseClient(old, release)
    let found = try await client.latest(.source)
    let m = try #require(found)
    await #expect(throws: ReleaseError.self) { try await client.latest(.universal) }
    #expect(try await client.download(m, .source) == bytes)
    guard env["RECEIPT_INSTALL_TEST"] == "1" else { return }
    let candidate = try Archive.stage(bytes, m, .source, config, in: scratch)
    let apps = scratch.appendingPathComponent("Applications")
    try fm.createDirectory(at: apps, withIntermediateDirectories: true)
    let target = apps.appendingPathComponent("Token Receipt.app")
    let priorApp = scratch.appendingPathComponent("previous.app")
    try fm.copyItem(at: candidate, to: priorApp)
    try oldData.write(to: priorApp.appendingPathComponent("Contents/Resources/Release.json"))
    let plist = priorApp.appendingPathComponent("Contents/Info.plist")
    try run(
        "/usr/bin/plutil", ["-replace", "CFBundleShortVersionString", "-string", old.version, plist.path])
    try run("/usr/bin/plutil", ["-replace", "CFBundleVersion", "-string", String(old.build), plist.path])
    try run("/usr/bin/codesign", ["--force", "--sign", "-", priorApp.path])
    try fm.createSymbolicLink(at: target, withDestinationURL: priorApp)
    #expect(throws: ReleaseError.self) { try Installer.replace(candidate, target, old) }
    try fm.removeItem(at: target)
    try fm.createDirectory(at: target, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try Installer.replace(candidate, target, old) }
    try fm.removeItem(at: target)
    let lock = open(apps.appendingPathComponent(".token-receipt.lock").path, O_CREAT | O_RDWR, 0o600)
    #expect(flock(lock, LOCK_EX | LOCK_NB) == 0)
    #expect(throws: ReleaseError.self) { try Installer.replace(priorApp, target, old) }
    close(lock)
    try Installer.replace(priorApp, target, old)
    #expect(try Installed.check(target, old).0.version == old.version)
    for launch in ["printf X", "exit 1", "exec /bin/sleep 11"] {
        #expect(throws: ReleaseError.self) {
            try Installer.replace(
                candidate, target, old,
                launch: { _ in try handoff(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", launch]) })
        }
        #expect(try Installed.check(target, old).0.version == old.version)
    }
    try Installer.replace(
        candidate, target, old,
        launch: { _ in
            try handoff(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "printf R; exec /bin/sleep 0.6"])
        })
    #expect(try Installed.check(target, config).0.version == config.version)
    #expect(throws: ReleaseError.self) { try Installer.replace(priorApp, target, old) }
    #expect(try fm.contentsOfDirectory(atPath: apps.path).count == 2)

    // Losing ownership must prevent both automatic rollback and cleanup.
    let interrupted = scratch.appendingPathComponent("interrupted")
    try fm.createDirectory(at: interrupted, withIntermediateDirectories: false)
    let destination = interrupted.appendingPathComponent("Token Receipt.app")
    try Installer.replace(priorApp, destination, old)
    var retained: URL?
    #expect(throws: ReleaseError.self) {
        try Installer.replace(candidate, destination, old) { _ in
            let children = try fm.contentsOfDirectory(at: interrupted, includingPropertiesForKeys: nil)
            guard let stage = children.first(where: { $0.lastPathComponent.hasPrefix(".token-receipt-") })
            else { throw ReleaseError("找不到暂存目录") }
            retained = stage
            try Data("changed".utf8).write(to: stage.appendingPathComponent("owner"))
            throw ReleaseError("模拟中断")
        }
    }
    let backup = try #require(retained).appendingPathComponent("Token Receipt.app")
    #expect(try Installed.check(backup, old).0.version == old.version)
    #expect(try Installed.check(destination, config).0.version == config.version)
}
