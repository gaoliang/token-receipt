import CryptoKit
import Foundation
import Localizations

package struct ReleaseError: LocalizedError {
    package enum Reason: Sendable { case failure, unavailable, launchRolledBack }
    package let errorDescription: String?
    package let reason: Reason

    package init(_ description: String, reason: Reason = .failure) {
        errorDescription = description
        self.reason = reason
    }
}

package struct Version: Comparable, Sendable, CustomStringConvertible {
    let components: [Int32]
    package init?(_ string: String) {
        let pieces = string.split(separator: ".", omittingEmptySubsequences: false)
        let values = pieces.compactMap { Int32($0) }
        guard pieces.count == 3, values.count == 3, values.allSatisfy({ $0 >= 0 }),
            values.map(String.init).joined(separator: ".") == string
        else { return nil }
        components = values
    }

    package static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }
    package var description: String { components.map(String.init).joined(separator: ".") }
}

package struct Identity: Decodable, Sendable {
    package let version: String
    package let build: Int32
    package let repository: String
    package let package: String
    package let bundleID: String
    package let teamID: String
    package let publicKey: String
    package let minimumOS: String
    package let help: String
    package let website: String?
    package var valid: Bool {
        func matches(_ s: String, _ pattern: String) -> Bool {
            s.range(of: pattern, options: .regularExpression)?.isEmpty == false && !s.contains("\n")
        }
        guard let key = Data(base64Encoded: publicKey), key.count == 32,
            key.base64EncodedString() == publicKey
        else { return false }
        return Version(version) != nil && build > 0 && minimumOS == "13.0"
            && matches(repository, "^[A-Za-z0-9_-]+/[A-Za-z0-9_-][A-Za-z0-9._-]*$")
            && matches(package, "^@[a-z0-9_-]+/token-receipt$")
            && matches(bundleID, "^[a-zA-Z0-9-]+(\\.[a-zA-Z0-9-]+)+$")
    }

    package func trusts(_ other: Identity) -> Bool {
        valid && other.valid && other.repository == repository && other.package == package
            && other.bundleID == bundleID && other.publicKey == publicKey && other.teamID == teamID
            && other.minimumOS == minimumOS
    }

    package static func read(_ file: URL) throws -> Identity {
        let identity = try JSONDecoder().decode(Identity.self, from: Data(contentsOf: file))
        guard identity.valid else {
            throw ReleaseError(L10n.text("发行配置不完整", "The release settings are incomplete."))
        }
        return identity
    }
}

package enum Channel: String, Sendable { case source, universal }

/// A local build may have been the only way to run the previous version.
/// Only an explicit --build pins future updates to source.
package enum UpdatePolicy: Sendable, Equatable {
    case automatic
    case fixed(Channel)

    package var required: Channel? {
        if case .fixed(let channel) = self { return channel }
        return nil
    }

    package func preferred(for manifest: Manifest) -> Channel {
        required ?? (manifest.assets["universal"] == nil ? .source : .universal)
    }

    /// Authentication errors, unsafe archives, and failed rollbacks are final.
    /// A working source build of this exact version never needs rebuilding.
    package func shouldBuild(
        after error: Error, trying channel: Channel, current: String, release: Manifest
    ) -> Bool {
        guard self == .automatic, channel == .universal, release.universalSigning == "adhoc",
            current != release.version, let failure = error as? ReleaseError
        else { return false }
        return failure.reason == .unavailable || failure.reason == .launchRolledBack
    }
}

package struct Artifact: Decodable, Sendable {
    package let name: String
    package let size: Int
    package let sha256: String

    func check(_ tag: String, _ channel: String) -> Bool {
        name == "TokenReceipt-\(tag)-\(channel).zip" && size > 0 && size <= 16 * 1024 * 1024
            && sha256.utf8.count == 64
            && sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    package func verify(_ data: Data) throws {
        guard data.count == size,
            SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256
        else {
            throw ReleaseError(
                L10n.text("安装包长度或 SHA-256 校验失败", "The download size or SHA-256 checksum does not match."))
        }
    }
}

package struct Manifest: Decodable, Sendable {
    let schema: Int
    let repository: String
    let package: String
    let bundleID: String
    let channel: String
    let minimumOS: String
    let tag: String
    let mode: String
    let universalSigning: String?
    package let version: String
    package let build: Int32
    package let assets: [String: Artifact]

    package static func verify(
        _ data: Data, _ signature: Data, identity: Identity, expected: String, upgrade: Bool = true
    ) throws -> Self {
        let encoded = String(decoding: signature, as: UTF8.self)
        let base64 = encoded.hasSuffix("\n") ? String(encoded.dropLast()) : encoded
        guard identity.valid, data.count <= 262144, signature.count <= 1024,
            let raw = Data(base64Encoded: identity.publicKey), let sig = Data(base64Encoded: base64),
            sig.count == 64, sig.base64EncodedString() == base64,
            let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
            key.isValidSignature(sig, for: data)
        else { throw ReleaseError(L10n.text("发行清单签名无效", "The release manifest signature is invalid.")) }
        let m = try JSONDecoder().decode(Self.self, from: data)
        guard m.schema == 1, m.repository == identity.repository, m.package == identity.package,
            m.bundleID == identity.bundleID,
            m.channel == "stable", m.minimumOS == identity.minimumOS, m.version == expected,
            m.tag == "v" + expected,
            let version = Version(expected), let installed = Version(identity.version), m.build > 0,
            upgrade
                ? (version > installed && m.build > identity.build)
                : (version == installed && m.build == identity.build),
            ["source-only", "universal-and-source"].contains(m.mode),
            m.universalSigning
                == (m.mode == "universal-and-source" && identity.teamID.isEmpty ? "adhoc" : nil),
            Set(m.assets.keys) == (m.mode == "source-only" ? ["source"] : ["source", "universal"]),
            m.assets.allSatisfy({ $0.value.check(expected, $0.key) })
        else {
            throw ReleaseError(
                L10n.text("发行身份、版本或安装清单不符", "The publisher, version or installation manifest does not match.")
            )
        }
        return m
    }
}

package protocol ReleaseTransport: Sendable {
    func data(_ url: URL, limit: Int) async throws -> Data
}

enum RegistryError: Error { case packageNotFound }

package final class PublicTransport: NSObject, ReleaseTransport, URLSessionTaskDelegate, @unchecked Sendable {
    package override init() { super.init() }

    package static func allowed(_ u: URL, hop: Int = 0) -> Bool {
        let hosts =
            hop == 0
            ? ["registry.npmjs.org", "github.com", "api.github.com"]
            : ["release-assets.githubusercontent.com"]
        return hop <= 3 && u.scheme == "https" && hosts.contains(u.host ?? "")
            && (u.port == nil || u.port == 443) && u.user == nil && u.password == nil && u.fragment == nil
            && (hop > 0 || u.query == nil)
    }

    package func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let hop = (Int(task.taskDescription ?? "") ?? 0) + 1
        task.taskDescription = String(hop)
        guard task.originalRequest?.url?.host == "github.com", let src = response.url,
            Self.allowed(src, hop: hop - 1),
            let target = request.url, Self.allowed(target, hop: hop)
        else {
            completionHandler(nil)
            return
        }
        completionHandler(URLRequest(url: target, timeoutInterval: 15))
    }

    package func data(_ url: URL, limit: Int) async throws -> Data {
        guard Self.allowed(url) else { throw ReleaseError(L10n.text("更新地址无效", "The update URL is invalid.")) }
        let c = URLSessionConfiguration.ephemeral
        c.urlCredentialStorage = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 60
        let session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("TokenReceipt", forHTTPHeaderField: "User-Agent")
        let (bytes, res) = try await session.bytes(for: request)
        guard let response = res as? HTTPURLResponse, response.statusCode == 200 else {
            let status = (res as? HTTPURLResponse)?.statusCode
            if status == 404 && url.host == "registry.npmjs.org" {
                throw RegistryError.packageNotFound
            }
            throw ReleaseError(
                L10n.text(
                    "无法下载更新，请检查网络或等发行完成",
                    "Unable to download the update. Check your connection or try again after publication."),
                reason: [404, 408, 500, 502, 503, 504].contains(status ?? 0) ? .unavailable : .failure)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else {
                throw ReleaseError(L10n.text("下载超过大小限制", "The download exceeds the size limit."))
            }
            data.append(byte)
        }
        return data
    }
}

package struct ReleaseClient: Sendable {
    package let identity: Identity
    package let transport: any ReleaseTransport

    package init(_ identity: Identity, _ transport: any ReleaseTransport = PublicTransport()) {
        self.identity = identity
        self.transport = transport
    }

    func endpoint(_ version: String, _ asset: String) -> URL {
        URL(
            string: "https://github.com/" + identity.repository + "/releases/download/v" + version + "/"
                + asset)!
    }

    /// A signed GitHub release can be available before the first npm publish.
    /// Never use a network failure or invalid registry response as a fallback.
    func publishedVersion() async throws -> Version {
        struct Metadata: Decodable { let name: String, version: String }
        struct GitHubRelease: Decodable { let tagName: String, draft: Bool, prerelease: Bool }
        let invalid = ReleaseError(L10n.text("版本来源无效", "The version metadata is invalid."))
        guard identity.valid,
            let url = URL(
                string: "https://registry.npmjs.org/"
                    + identity.package.replacingOccurrences(of: "/", with: "%2F") + "/latest")
        else { throw ReleaseError(L10n.text("缺少公开更新配置", "Public updates have not been configured.")) }
        let limit = 262144
        let decoder = JSONDecoder()
        let raw: Data
        do {
            raw = try await transport.data(url, limit: limit)
        } catch RegistryError.packageNotFound {
            guard
                let github = URL(
                    string: "https://api.github.com/repos/" + identity.repository + "/releases/latest")
            else { throw invalid }
            let data = try await transport.data(github, limit: limit)
            guard data.count <= limit else { throw invalid }
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let release = try decoder.decode(GitHubRelease.self, from: data)
            guard !release.draft, !release.prerelease, release.tagName.hasPrefix("v"),
                let version = Version(String(release.tagName.dropFirst()))
            else { throw invalid }
            return version
        }
        guard raw.count <= limit else { throw invalid }
        let metadata = try decoder.decode(Metadata.self, from: raw)
        guard metadata.name == identity.package, let version = Version(metadata.version) else {
            throw invalid
        }
        return version
    }

    package func latest(_ channel: Channel? = nil) async throws -> Manifest? {
        let version = try await publishedVersion()
        guard let local = Version(identity.version) else {
            throw ReleaseError(L10n.text("本地版本无效", "The local version is invalid."))
        }
        if version <= local { return nil }
        return try await manifest(version.description, for: channel, upgrade: true)
    }

    /// A legacy client can build this release once from source, then request
    /// the exact same signed release for a channel switch without downgrading.
    package func currentUniversal() async throws -> Manifest {
        try await manifest(identity.version, for: .universal, upgrade: false)
    }

    private func manifest(_ version: String, for channel: Channel?, upgrade: Bool) async throws -> Manifest {
        let bytes = try await transport.data(endpoint(version, "manifest.json"), limit: 262144)
        let sig = try await transport.data(endpoint(version, "manifest.json.sig"), limit: 1024)
        let manifest = try Manifest.verify(
            bytes, sig, identity: identity, expected: version, upgrade: upgrade)
        if let channel, manifest.assets[channel.rawValue] == nil {
            throw ReleaseError(
                L10n.text(
                    "新版仅提供源码，当前通用版保持不变",
                    "This release is source-only. Your universal app will remain installed."))
        }
        return manifest
    }

    package func download(_ m: Manifest, _ channel: Channel) async throws -> Data {
        guard let a = m.assets[channel.rawValue] else {
            throw ReleaseError(L10n.text("所选渠道没有安装包", "No installer is available for the selected channel."))
        }
        let data: Data
        do {
            data = try await transport.data(endpoint(m.version, a.name), limit: a.size)
        } catch let error as URLError where error.code == .timedOut {
            try Task.checkCancellation()
            throw ReleaseError(L10n.text("下载更新超时", "The update download timed out."), reason: .unavailable)
        }
        try a.verify(data)
        return data
    }
}
