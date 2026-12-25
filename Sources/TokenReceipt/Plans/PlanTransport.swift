import AppKit
import Darwin
import Foundation
import ReceiptCore

enum PlanTransport {
    static var antigravityClient: URL? { try? PlanCLI(.antigravity).executable }
    static var codexAvailable: Bool { (try? PlanCLI(.codex)) != nil }

    static func provider(_ plan: PlanID, key: String? = nil) -> PlanProvider {
        PlanProvider(
            plan, origin: .live,
            report: { _ in
                switch plan {
                case .codex, .antigravity:
                    let worker = Task.detached(priority: .utility) { try PlanCLI(plan).readUsage() }
                    return try await withTaskCancellationHandler(
                        operation: { try await worker.value },
                        onCancel: { worker.cancel() })
                case .vercel:
                    guard let key, !key.isEmpty, key.utf8.count <= 4096,
                        key.utf8.allSatisfy({ (33...126).contains($0) })
                    else { throw PlanError.authentication }
                    return (try await GatewayCredits.read(key), nil)
                }
            })
    }
}

/// Never forward a Gateway credential to a redirect, a shared cookie jar or a disk cache.
private final class GatewayCredits: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    static func read(_ key: String) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 15
        let client = URLSession(configuration: config, delegate: GatewayCredits(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: "https://ai-gateway.vercel.sh/v1/credits")!)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await client.bytes(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401, 403: throw PlanError.authentication
        default: throw PlanError.unavailable
        }
        var result = Data()
        for try await byte in bytes {
            guard result.count < PlanProvider.byteLimit else { throw PlanError.invalid }
            result.append(byte)
        }
        return result
    }
}

/// Execute only installed clients. Never interpret a shell command, use the
/// working checkout as a CLI workspace, or surface stdout/stderr in errors.
private struct PlanCLI {
    let plan: PlanID
    let executable: URL
    let extraNodeBin: String?

    private static func executableFile(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            && FileManager.default.isExecutableFile(atPath: path)
    }

    private static func parseSemver(_ name: String) -> [Int] {
        let trimmed = name.hasPrefix("v") || name.hasPrefix("V") ? String(name.dropFirst()) : name
        return trimmed.split(separator: ".").map { Int($0) ?? -1 }
    }

    private static func descendingVersions(_ a: String, _ b: String) -> Bool {
        let lhs = parseSemver(a)
        let rhs = parseSemver(b)
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left > right }
        }
        return a > b
    }

    private static func versionedNodeBinDirectories(home: String) -> [String] {
        let fm = FileManager.default
        let specs: [(root: String, suffix: String)] = [
            ("\(home)/.nvm/versions/node", "bin"),
            ("\(home)/.local/share/fnm/node-versions", "installation/bin"),
            ("\(home)/Library/Application Support/fnm/node-versions", "installation/bin"),
            ("\(home)/.local/share/mise/installs/node", "bin"),
            ("\(home)/.asdf/installs/nodejs", "bin"),
        ]
        var result = [String]()
        for spec in specs {
            guard let entries = try? fm.contentsOfDirectory(atPath: spec.root) else { continue }
            for entry in entries.sorted(by: descendingVersions) {
                let candidate = "\(spec.root)/\(entry)/\(spec.suffix)"
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: candidate, isDirectory: &isDir), isDir.boolValue {
                    result.append(candidate)
                }
            }
        }
        return result
    }

    init(_ plan: PlanID) throws {
        self.plan = plan
        let command = plan == .codex ? "codex" : "agy"
        let override = plan == .codex ? "CODEX_CLI_PATH" : "AGY_CLI_PATH"
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let staticDirs = [
            "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin",
            "\(home)/.antigravity/bin", "\(home)/.antigravity/antigravity/bin",
            "\(home)/.volta/bin", "\(home)/.npm-global/bin", "\(home)/.npm/bin",
            "\(home)/.asdf/shims", "\(home)/.local/share/mise/shims",
            "\(home)/.fnm/aliases/default/bin", "\(home)/.nvm/current/bin",
            "\(home)/Library/pnpm", "\(home)/.local/share/pnpm",
            "\(home)/.bun/bin", "\(home)/.yarn/bin",
        ]
        let versionedDirs = Self.versionedNodeBinDirectories(home: home)
        let directories = staticDirs + versionedDirs
        let discoveredNodeBin = directories.first { Self.executableFile($0 + "/node") }

        if let path = ProcessInfo.processInfo.environment[override] {
            guard path.hasPrefix("/"), Self.executableFile(path) else {
                throw PlanError.missingTool
            }
            executable = URL(fileURLWithPath: path)
            extraNodeBin = discoveredNodeBin
            return
        }
        var candidates = [String]()
        if plan == .codex {
            // Launch Services also finds a renamed or relocated Codex app.
            let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
            let installed = [app?.path, "/Applications/Codex.app", "/Applications/ChatGPT.app"].compactMap {
                $0
            }
            for path in installed where Bundle(path: path)?.bundleIdentifier == "com.openai.codex" {
                let resources = path + "/Contents/Resources/"
                candidates += [
                    resources + "codex-cli/CodexCLI.app/Contents/MacOS/codex", resources + "codex",
                ]
            }
        }
        candidates += directories.map { $0 + "/" + command }
        guard
            let path = candidates.first(where: Self.executableFile)
        else { throw PlanError.missingTool }
        executable = URL(fileURLWithPath: path)
        extraNodeBin = discoveredNodeBin
    }

    func readUsage() throws -> (limits: Data, activity: Data?) {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = plan == .codex ? ["app-server"] : ["usage", "--json"]
        var env = ProcessInfo.processInfo.environment.filter {
            [
                "HOME", "USER", "LOGNAME", "LANG", "TMPDIR", "CODEX_HOME", "HTTPS_PROXY", "NO_PROXY",
                "HTTP_PROXY",
            ].contains($0.key)
        }
        let executableDir = executable.deletingLastPathComponent().path
        var pathEntries = [executableDir]
        if let extraNodeBin, extraNodeBin != executableDir { pathEntries.append(extraNodeBin) }
        pathEntries += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        env["PATH"] = pathEntries.joined(separator: ":")
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        env["BROWSER"] = "/usr/bin/false"
        process.environment = env
        let workingDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: workingDirectory) }
        process.currentDirectoryURL = workingDirectory
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let writer = input.fileHandleForWriting
        let reader = output.fileHandleForReading
        defer {
            try? writer.close()
            for _ in 0..<10 where process.isRunning { usleep(10_000) }
            try? reader.close()
            if process.isRunning {
                process.terminate()
                for _ in 0..<10 where process.isRunning { usleep(10_000) }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                process.waitUntilExit()
            }
        }
        if plan == .codex {
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
            let request: [String: Any] = [
                "method": "initialize", "id": 0,
                "params": [
                    "clientInfo": ["name": "token_receipt", "title": "Token Receipt", "version": version]
                ],
            ]
            try writer.write(contentsOf: JSONSerialization.data(withJSONObject: request) + [10])
        } else {
            try writer.close()
        }

        // The server stays open until EOF. Poll a bounded chunk at a time so
        // cancellation and a silent CLI cannot block the menu bar indefinitely.
        var deadline = ContinuousClock.now.advanced(by: .seconds(15))
        var limits: Data?
        var poller = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = Data()
        var received = 0
        var bytes = [UInt8](repeating: 0, count: 8192)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let ready = poll(&poller, 1, 100)
            if ready < 0 && errno != EINTR {
                if let limits { return (limits, nil) }
                throw PlanError.unavailable
            }
            if ready <= 0 { continue }
            let length = read(reader.fileDescriptor, &bytes, bytes.count)
            if length < 0 && errno == EINTR { continue }
            guard length >= 0 else {
                if let limits { return (limits, nil) }
                throw PlanError.unavailable
            }
            if length == 0 {
                if let limits { return (limits, nil) }
                while process.isRunning && ContinuousClock.now < deadline {
                    try Task.checkCancellation()
                    usleep(10_000)
                }
                guard !process.isRunning else { throw PlanError.timedOut }
                guard plan == .antigravity, process.terminationStatus == 0, !buffer.isEmpty else {
                    throw PlanError.authentication
                }
                return (buffer, nil)
            }
            received += length
            if received > PlanProvider.byteLimit, let limits { return (limits, nil) }
            guard received <= PlanProvider.byteLimit else { throw PlanError.invalid }
            buffer.append(contentsOf: bytes.prefix(length))
            guard plan == .codex else { continue }
            while let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<end])
                buffer.removeSubrange(...end)
                guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                    let id = event["id"] as? Int, event["method"] == nil
                else { continue }
                if let limits {
                    guard id == 2 else { continue }
                    return (limits, event["error"] == nil ? line : nil)
                }
                guard event["error"] == nil else { throw PlanError.authentication }
                if id == 0 {
                    let query = """
                        {"method":"initialized"}
                        {"method":"account/rateLimits/read","id":1}

                        """
                    try writer.write(contentsOf: Data(query.utf8))
                } else if id == 1 {
                    // Older servers may reject or ignore this optional method.
                    // Never lose the valid allowance while waiting for history.
                    limits = line
                    deadline = min(deadline, ContinuousClock.now.advanced(by: .seconds(2)))
                    let history = #"{"method":"account/usage/read","id":2}"#
                    do {
                        try writer.write(contentsOf: Data(history.utf8) + [10])
                    } catch {
                        return (line, nil)
                    }
                }
            }
        }
        if let limits { return (limits, nil) }
        throw PlanError.timedOut
    }
}
