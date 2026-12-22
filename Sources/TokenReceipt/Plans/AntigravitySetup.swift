import AppKit
import ReceiptCore

/// Installation and login run only from explicit, confirmed menu actions.
/// Refreshing a receipt never starts either flow.
extension Machine {
    func antigravityMenu(_ menu: NSMenu, enabled: Bool) {
        if let setup = antigravitySetup {
            menu.item(setup.title)
            return
        }
        if plans[.antigravity]?.provider.origin == .live {
            menu.item(L10n.text("移除 Antigravity", "Remove Antigravity"), "minus.circle", enabled: enabled) {
                self.removePlan(.antigravity)
            }
        }
        let client = PlanTransport.antigravityClient
        if let client {
            menu.item(
                L10n.text("读取额度", "Read allowance"), "arrow.clockwise", on: manualQuota, enabled: enabled
            ) {
                self.selectPlan(PlanTransport.provider(.antigravity))
            }
            menu.item(L10n.text("用 Google 账号登录…", "Sign in with Google…"), enabled: enabled) {
                self.startSetup(.login(client))
            }
            menu.item(L10n.text("仅手动刷新 · 需要 agy 1.5.22+", "Manual refresh only · agy 1.5.22+"))
        } else if ProcessInfo.processInfo.environment["AGY_CLI_PATH"] != nil {
            menu.item(L10n.text("请修正 AGY_CLI_PATH 路径", "Check the AGY_CLI_PATH override"))
        } else {
            menu.item(L10n.text("桌面版读取额度需配合官方 agy", "The desktop app needs the official agy client"))
            if let brew = AntigravitySetup.homebrew {
                menu.item(
                    L10n.text("使用 Homebrew 安装 agy…", "Install agy with Homebrew…"),
                    "arrow.down.circle", enabled: enabled
                ) { self.startSetup(.install(brew)) }
            }
        }
        menu.item(L10n.text("安装和登录指南…", "Setup and sign-in guide…"), "questionmark.circle") {
            let prompt = NSAlert()
            prompt.messageText = L10n.text("连接 Antigravity", "Connect Antigravity")
            prompt.informativeText = L10n.text(
                "在终端运行以下命令，或打开 Google 指南下载官方工具。\n\nbrew install --cask antigravity-cli\nagy login\n\n若桌面账号已生效，可跳过登录。完成后回到此菜单，点「读取额度」。",
                "Run these commands in Terminal or follow Google's setup guide.\n\nbrew install --cask antigravity-cli\nagy login\n\nSkip sign-in if the desktop account is already available. Then choose Read allowance here."
            )
            prompt.addButton(withTitle: L10n.text("Google 官方指南", "Google guide"))
            prompt.addButton(withTitle: L10n.text("关闭", "Close"))
            if self.modal(prompt) == .alertFirstButtonReturn {
                NSWorkspace.shared.open(AntigravitySetup.guide)
            }
        }
    }

    private func startSetup(_ action: AntigravitySetup) {
        guard !testing, !demo, antigravitySetup == nil else { return }
        let prompt = NSAlert()
        prompt.messageText = action.confirmation
        prompt.informativeText = action.explanation
        prompt.addButton(withTitle: L10n.text("继续", "Continue"))
        prompt.addButton(withTitle: L10n.text("取消", "Cancel")).keyEquivalent = "\u{1b}"
        guard modal(prompt) == .alertFirstButtonReturn else { return }
        guard !scene.busy, !exporter.busy else { return }
        let previous = plans[.antigravity]
        if let existing = previous, existing.manual {
            existing.cancel()
            if showingOverview {
                if manualQuota { latest = nil }
                updateOverview()
            } else if manualQuota {
                invalidatePaper()
            }
        }
        antigravitySetup = action
        let generation = ledger.generation
        updateStatus()
        setupTask = Task {
            let success = await action.run()
            antigravitySetup = nil
            setupTask = nil
            if quitAfterSetup {
                NSApp.reply(toApplicationShouldTerminate: true)
                return
            }
            updateStatus()
            guard success, PlanTransport.antigravityClient != nil else {
                if manualQuota, visible, !showingOverview { showPlan() }
                alert(L10n.text("设置未完成", "Setup incomplete"), action.recovery)
                return
            }
            completePlanSetup(
                PlanTransport.provider(.antigravity), replacing: previous, startedOn: generation)
        }
    }
}

enum AntigravitySetup: Sendable {
    case install(URL)
    case login(URL)

    static let guide = URL(string: "https://antigravity.google/docs/install/?tab=cli")!
    static var homebrew: URL? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }
    var title: String {
        switch self {
        case .install: return L10n.text("正在安装 agy…", "Installing agy…")
        case .login: return L10n.text("等待 Google 登录…", "Waiting for Google…")
        }
    }
    var confirmation: String {
        switch self {
        case .install: return L10n.text("安装 Antigravity CLI？", "Install Antigravity CLI?")
        case .login: return L10n.text("打开 Google 登录？", "Open Google sign-in?")
        }
    }
    var explanation: String {
        switch self {
        case .install:
            return L10n.text(
                "通过本机 Homebrew 执行以下命令，安装后读取一次额度。登录由 Google 官方工具处理。",
                "Homebrew will run the command below and Token Receipt will read your quota once. Google handles sign-in."
            )
                + "\n\nbrew install --cask antigravity-cli"
        case .login(let client):
            return L10n.text(
                "执行 agy login，完成浏览器验证后读取一次额度。",
                "Run agy login and read the allowance after browser verification.") + "\n\n" + client.path
        }
    }
    var recovery: String {
        switch self {
        case .install:
            return L10n.text(
                "请在终端检查 Homebrew 安装结果或打开安装指南。", "Check Homebrew in Terminal or open the setup guide.")
        case .login:
            return L10n.text(
                "请在终端运行 agy login，然后在菜单中读取额度。", "Run agy login in Terminal, then select Read allowance.")
        }
    }

    func run() async -> Bool {
        let process = Process()
        switch self {
        case .install(let brew):
            process.executableURL = brew
            process.arguments = ["install", "--cask", "antigravity-cli"]
        case .login(let agy):
            process.executableURL = agy
            process.arguments = ["login"]
        }
        var environment = ProcessInfo.processInfo.environment.filter {
            ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "HTTPS_PROXY", "NO_PROXY", "HTTP_PROXY"].contains(
                $0.key)
        }
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard !Task.isCancelled else { return false }
        do { try process.run() } catch { return false }
        let deadline = ContinuousClock.now.advanced(by: .seconds(600))
        while process.isRunning {
            if ContinuousClock.now >= deadline || Task.isCancelled {
                if case .login = self {
                    process.terminate()
                    for _ in 0..<20 where process.isRunning { usleep(10_000) }
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    process.waitUntilExit()
                    return false
                }
                // Homebrew owns the transaction. Never kill a package manager
                // partway through an installation.
                await Task.detached { process.waitUntilExit() }.value
                break
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return process.terminationStatus == 0
    }
}
