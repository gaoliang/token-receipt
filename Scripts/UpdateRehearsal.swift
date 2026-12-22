#if RECEIPT_INTEGRATION
    import AppKit
    import ReleaseKit

    /// Only embedded in the two ephemeral packages produced by rehearsal.cjs.
    /// The app still verifies the publisher, manifest, ZIP and every app on disk.
    struct Rehearsal: ReleaseTransport {
        let root: URL
        let published: Identity

        static func home(_ identity: Identity) throws -> URL {
            guard let path = ProcessInfo.processInfo.environment["HOME"],
                identity.bundleID.hasPrefix("local.tokenreceipt.integration.")
            else { throw ReleaseError("Invalid test identity") }
            let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
            guard root.lastPathComponent.hasPrefix("token-receipt-rehearsal-"),
                try Data(contentsOf: root.appendingPathComponent("owner")) == Data(identity.bundleID.utf8)
            else { throw ReleaseError("Invalid test directory") }
            return root
        }

        init(_ installed: Identity) throws {
            root = try Self.home(installed).appendingPathComponent("releases/0.0.2")
            published = try Identity.read(root.appendingPathComponent("fixture.json"))
            guard installed.trusts(published) else { throw ReleaseError("Wrong release identity") }
        }

        func data(_ url: URL, limit: Int) async throws -> Data {
            guard PublicTransport.allowed(url) else { throw ReleaseError("Unexpected URL") }
            let bytes: Data
            if url.host == "registry.npmjs.org" {
                guard url.path.removingPercentEncoding == "/" + published.package + "/latest" else {
                    throw ReleaseError("Unexpected package")
                }
                bytes = try JSONSerialization.data(withJSONObject: [
                    "name": published.package, "version": published.version,
                ])
            } else {
                let asset = url.lastPathComponent
                let base = "/" + published.repository + "/releases/download/v" + published.version + "/"
                guard url.host == "github.com", url.path == base + asset,
                    ["manifest.json", "manifest.json.sig", "TokenReceipt-0.0.2-source.zip"].contains(asset)
                else { throw ReleaseError("Unexpected release asset") }
                bytes = try Data(contentsOf: root.appendingPathComponent(asset))
            }
            guard bytes.count <= limit else { throw ReleaseError("Oversized response") }
            return bytes
        }
    }

    extension Machine {
        func runUpdateRehearsal() {
            // The isolated app creates a real AppKit status item. Keep it out
            // of the user's menu bar while the two test builds are compiling.
            guard status.button != nil else { exit(2) }
            status.isVisible = false
            Task {
                do {
                    if !args.contains("--handoff") {
                        print("AppKit initialized. Checking the installed app and update channel.")
                    }
                    guard let config = updates.config, updates.channel == .source else {
                        throw ReleaseError("Missing signed source app")
                    }
                    let home = try Rehearsal.home(config)
                    let mode = try Data(contentsOf: home.appendingPathComponent("mode"))
                    let rollback = mode == Data("rollback".utf8)
                    let target = home.appendingPathComponent("Applications/Token Receipt.app")
                    guard Bundle.main.bundleURL.resolvingSymlinksInPath().path == target.path else {
                        throw ReleaseError("Unexpected application location")
                    }
                    let rejected = home.appendingPathComponent("rejected")
                    if args.contains("--handoff") {
                        guard config.version == "0.0.2", config.build == 2,
                            try await updates.client(config).latest(.source) == nil
                        else { throw ReleaseError("Child did not observe the current release") }
                        if rollback {
                            try Data(config.version.utf8).write(to: rejected)
                            exit(19)
                        }
                        FileHandle.standardOutput.write(Data([0x52]))
                        try await pause(1)
                        try Data(config.version.utf8).write(to: home.appendingPathComponent("ready"))
                        exit(0)
                    }
                    guard args.contains("--exercise-update"), config.version == "0.0.1",
                        config.build == 1, rollback || mode == Data("upgrade".utf8)
                    else { throw ReleaseError("Invalid update scenario") }

                    // The daily check offers a signed version. Only clicking
                    // the visible banner should begin this install.
                    prefs.auto = true
                    prefs.installWhenIdle = false
                    updates.check(auto: true)
                    await updates.work?.value
                    if let error = updates.rehearsalError { throw error }
                    resize()
                    let banner = scene.updateButton
                    guard updates.available?.version == "0.0.2", canUpdate, !updates.installing,
                        !banner.isHidden, banner.isEnabled, scene.head.update,
                        banner.title.contains("0.0.2"), scene.bounds.contains(banner.frame),
                        status.button?.toolTip?.contains("0.0.2") == true,
                        makeMenu().items[1].title == banner.title
                    else {
                        throw ReleaseError("Update was not offered")
                    }
                    print("Found 0.0.2. Building the verified update.")
                    banner.performClick(nil)
                    await updates.work?.value
                    guard rollback, updates.rehearsalError != nil else {
                        throw updates.rehearsalError ?? ReleaseError("Unexpected handoff result")
                    }
                    guard try Data(contentsOf: rejected) == Data("0.0.2".utf8),
                        try Installed.check(target, config).0.version == config.version
                    else { throw ReleaseError("Rollback did not restore the original app") }
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }
            }
        }
    }
#endif
