import AppKit
import Localizations
import ReleaseKit

/// Release metadata is trusted only inside a packaged app. The development
/// product and deterministic rendering modes never construct a network client.
@MainActor final class Updates {
    unowned let machine: Machine
    let config: Identity?
    let channel: Channel
    let policy: UpdatePolicy
    private var pendingMigration = false
    private(set) var installingChannel: Channel? { didSet { machine.updateStatus() } }
    private(set) var available: Manifest? { didSet { machine.updateStatus() } }
    // Revalidate a pending offer once on relaunch. Only a verified manifest
    // in this process is allowed to enable the install action.
    private var resumedOffer = false
    var checking = false { didSet { machine.updateStatus() } }
    var installing = false { didSet { machine.updateStatus() } }
    var automatic = false
    var work: Task<Void, Never>?, id = UUID()
    #if RECEIPT_INTEGRATION
        var rehearsalError: Error?
    #endif

    init(_ machine: Machine) {
        self.machine = machine
        let app = Bundle.main
        if !machine.testing && !machine.demo && !args.contains("--render-dir") && !args.contains("--scenario")
            && !args.contains("--at"),
            app.bundleURL.pathExtension == "app", let root = app.resourceURL,
            let info = try? Identity.read(root.appendingPathComponent("Release.json")),
            info.bundleID == app.bundleIdentifier,
            let trust = try? Installed.check(app.bundleURL, info)
        {
            config = info
            channel = trust.1
            let pinned = channel == .source && !Installed.usesAutomaticSource(app.bundleURL)
            policy = pinned || !info.teamID.isEmpty ? .fixed(channel) : .automatic
            // The two original clients always compile. After their handoff,
            // try the same signed release once, without another version prompt.
            pendingMigration =
                policy == .automatic && channel == .source
                && Installed.isLegacySource(app.bundleURL) && args.contains("--handoff")
        } else {
            config = nil
            channel = .source
            policy = .fixed(.source)
        }
    }

    func due() {
        guard let config, machine.prefs.auto, !checking, !installing else { return }
        if pendingMigration {
            guard readiness(automatic: true) == .proceed else { return }
            pendingMigration = false
            check(auto: true, migrate: true)
            return
        }
        let previous = machine.prefsStore.object(forKey: "lastCheck") as? Date ?? .distantPast
        let pending = machine.prefsStore.string(forKey: "updateOfferedTo") == config.version
        let resume = pending && !resumedOffer
        if resume || Date().timeIntervalSince(previous) >= 86400 { check(auto: true) }
    }

    func installOfferedWhenIdle() {
        guard machine.prefs.auto, machine.prefs.installWhenIdle, !checking, !installing,
            let available
        else { return }
        install(available, auto: true)
    }

    func cancelAutomatic() {
        guard automatic else { return }
        work?.cancel()
        work = nil
        id = UUID()
        checking = false
        installing = false
        installingChannel = nil
    }

    func client(_ config: Identity) throws -> ReleaseClient {
        #if RECEIPT_INTEGRATION
            return ReleaseClient(config, try Rehearsal(config))
        #else
            return ReleaseClient(config)
        #endif
    }

    private func report(_ title: String, _ error: Error) {
        #if RECEIPT_INTEGRATION
            rehearsalError = error
        #else
            machine.alert(title, error.localizedDescription)
        #endif
    }

    func check(auto: Bool, migrate: Bool = false) {
        guard let config, !checking, !installing else { return }
        if !auto, let available {
            install(available, auto: false)
            return
        }
        #if !RECEIPT_INTEGRATION
            if !migrate {
                resumedOffer = true
                machine.prefsStore.set(Date(), forKey: "lastCheck")
            }
        #endif
        automatic = auto
        checking = true
        let token = UUID()
        id = token
        work = Task {
            do {
                let client = try client(config)
                if migrate {
                    let release = try await client.currentUniversal()
                    guard token == id else { return }
                    checking = false
                    install(release, auto: true)
                    return
                }
                let m = try await client.latest(policy.required)
                guard token == id else { return }
                checking = false
                available = m
                #if !RECEIPT_INTEGRATION
                    machine.prefsStore.set(m == nil ? nil : config.version, forKey: "updateOfferedTo")
                #endif
                if auto {
                    installOfferedWhenIdle()
                } else if m == nil {
                    machine.alert(L10n.text("已是最新版本", "You're up to date"), "Token Receipt " + config.version)
                }
            } catch {
                guard token == id else { return }
                checking = false
                if !auto { report(L10n.text("检查更新失败", "Unable to check for updates"), error) }
            }
        }
    }

    enum Readiness {
        case cancel, wait, proceed
    }

    func readiness(automatic: Bool) -> Readiness {
        if automatic && (!machine.prefs.auto || machine.ride != nil) { return .cancel }
        guard
            (!automatic || (!machine.visible && machine.settingsWindow == nil)) && machine.ride == nil
                && !machine.finishing
                && !machine.exporter.busy && machine.menuDepth == 0 && machine.dialogDepth == 0
                && !machine.scene.busy && !machine.scene.head.editing && machine.scene.state != .feeding
                && !machine.thermalPrinter.isBusy
                && machine.calibrator == nil && machine.antigravitySetup == nil
        else { return .wait }
        return .proceed
    }

    private func waitForIdle(_ auto: Bool) async throws {
        while true {
            try Task.checkCancellation()
            switch readiness(automatic: auto) {
            case .proceed: return
            case .cancel: throw CancellationError()
            case .wait: try await pause(0.5)
            }
        }
    }

    func install(_ m: Manifest, auto: Bool) {
        guard let config, !installing else { return }
        automatic = auto
        installing = true
        let token = UUID()
        id = token
        work = Task {
            defer {
                if id == token {
                    installing = false
                    installingChannel = nil
                }
            }
            do {
                let preferred = policy.preferred(for: m)
                do {
                    try await stageAndInstall(m, config, mode: preferred, auto: auto, token: token)
                } catch {
                    guard id == token,
                        policy.shouldBuild(
                            after: error, trying: preferred, current: config.version, release: m)
                    else { throw error }
                    automatic = auto
                    try await stageAndInstall(m, config, mode: .source, auto: auto, token: token)
                }
                NSApp.terminate(nil)
            } catch is CancellationError {} catch {
                if !auto && token == id { report(L10n.text("未能安装更新", "Unable to install the update"), error) }
            }
        }
    }

    /// Leave the temporary directory's scope before asking AppKit to exit.
    private func stageAndInstall(
        _ manifest: Manifest, _ identity: Identity, mode: Channel, auto: Bool, token: UUID
    ) async throws {
        let target = Bundle.main.bundleURL
        guard target.lastPathComponent == "Token Receipt.app" else {
            throw ReleaseError(
                L10n.text("请先将应用放入可写的应用程序目录", "Move the app to a writable Applications folder first."))
        }
        installingChannel = mode
        try await waitForIdle(auto)
        let automaticSource = mode == .source && policy == .automatic
        let bytes = try await client(identity).download(manifest, mode)
        try Task.checkCancellation()
        let scratch = try privateDirectory(in: FileManager.default.temporaryDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let candidate = try await Task.detached(priority: .utility) {
            try Archive.stage(bytes, manifest, mode, identity, in: scratch, automaticSource: automaticSource)
        }.value
        try await waitForIdle(auto)
        guard id == token else { throw CancellationError() }
        try await commit(candidate, to: target, identity: identity)
    }

    /// Once replacement starts, finish the exchange or rollback before accepting
    /// new interactions. Signature checks and the child handshake can take seconds.
    private func commit(_ candidate: URL, to target: URL, identity: Identity) async throws {
        automatic = false
        machine.settingsWindow?.close()
        let wasEnabled = machine.status.button?.isEnabled ?? true
        let ignoredEvents = machine.panel.ignoresMouseEvents
        machine.status.button?.isEnabled = false
        machine.panel.ignoresMouseEvents = true
        machine.dialogDepth += 1
        defer {
            machine.dialogDepth -= 1
            machine.status.button?.isEnabled = wasEnabled
            machine.panel.ignoresMouseEvents = ignoredEvents
        }
        let switchChannel = policy == .automatic && installingChannel != channel
        try await Task.detached(priority: .userInitiated) {
            try Installer.replace(
                candidate, target, identity, allowSwitch: switchChannel, launch: { try handoff($0) })
        }.value
    }
}

extension Machine {
    var releaseEnabled: Bool { updates.config != nil }
    var publicHelp: URL? { webLink(updates.config?.help) }
    var website: URL? { webLink(updates.config?.website) }

    private func webLink(_ link: String?) -> URL? {
        guard let link, let url = URL(string: link), url.scheme == "https",
            url.host != nil, url.user == nil, url.password == nil
        else { return nil }
        return url
    }

    var updateTitle: String {
        var title =
            L10n.text("检查更新 · ", "Check for updates · ")
            + (updates.config?.version ?? L10n.text("开发版", "Development"))
        if let m = updates.available {
            title = L10n.text("更新到 v\(m.version) 并重启", "Update to v\(m.version) & restart")
            if ride != nil || finishing {
                title = L10n.text("打表结束后可更新至 v", "Update after trip · v") + m.version
            }
        }
        if updates.checking { title = L10n.text("正在检查更新…", "Checking for updates…") }
        if updates.installing {
            if updates.automatic && (visible || settingsWindow != nil) {
                return L10n.text("收起小票并关闭设置后自动更新", "Close receipt and settings to update")
            }
            title =
                updates.installingChannel == .source
                ? L10n.text("正在编译更新…", "Building update…")
                : L10n.text("正在安装更新…", "Installing update…")
        }
        return title
    }

    var canUpdate: Bool {
        releaseEnabled && !updates.checking && !updates.installing
            && (updates.available == nil || (ride == nil && !finishing))
    }

    @objc func updateClicked() {
        guard canUpdate else { return }
        interact()
        updates.check(auto: false)
    }

    func updateMenu(_ menu: NSMenu) {
        menu.item(
            updateTitle, updates.available == nil ? "arrow.down.circle" : "arrow.down.circle.fill",
            enabled: canUpdate
        ) { self.updateClicked() }
    }
}

/// The CLI invokes only the authenticated candidate's own installer. No command
/// line argument can override the destination or the trust root.
func installFromCLI() throws {
    L10n.language = .system
    let app = Bundle.main.bundleURL
    let config = try Identity.read(app.appendingPathComponent("Contents/Resources/Release.json"))
    #if RECEIPT_INTEGRATION
        let home = try Rehearsal.home(config)
    #else
        let home = FileManager.default.homeDirectoryForCurrentUser
    #endif
    let folder = home.appendingPathComponent("Applications")
    let target = folder.appendingPathComponent("Token Receipt.app")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let currentPID = ProcessInfo.processInfo.processIdentifier
    let matching = NSRunningApplication.runningApplications(withBundleIdentifier: config.bundleID).filter {
        $0.processIdentifier != currentPID
            && $0.bundleURL?.standardizedFileURL == target.standardizedFileURL
    }
    if !matching.isEmpty {
        for instance in matching { instance.terminate() }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && matching.contains(where: { !$0.isTerminated }) {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if matching.contains(where: { !$0.isTerminated }) {
            throw ReleaseError(L10n.text("请先退出已安装的 Token 小票后再试。", "Quit Token Receipt and try again."))
        }
    }
    let launch: ((URL) throws -> Void)? = args.contains("--no-open") ? nil : { try handoff($0) }
    try Installer.replace(app, target, config, allowSwitch: args.contains("--switch-channel"), launch: launch)
}
