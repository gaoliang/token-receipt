import Foundation
import ReceiptCore

/// The receipt and settings use the same next step. A selected plan remains
/// connected while the user views another receipt or waits for a manual read.
enum PlanAction: Equatable {
    case connect, refresh, retry, key, missingCodex, guide
    case install(URL)
    case login(URL)
    case busy(String)

    var title: String {
        switch self {
        case .connect: return L10n.text("接入", "Connect")
        case .refresh: return L10n.text("刷新", "Refresh")
        case .retry: return L10n.text("重试", "Retry")
        case .key: return L10n.text("输入密钥…", "Enter key…")
        case .missingCodex: return L10n.text("如何接入…", "How to connect…")
        case .guide: return L10n.text("安装指南…", "Setup guide…")
        case .install: return L10n.text("安装并接入…", "Install & connect…")
        case .login: return L10n.text("用 Google 登录…", "Sign in with Google…")
        case .busy(let status): return status
        }
    }

    var isBusy: Bool {
        if case .busy = self { return true }
        return false
    }

    static func antigravity(client: URL?, installer: URL?, connected: Bool, failure: PlanError?) -> Self {
        guard let client else { return installer.map(Self.install) ?? .guide }
        if failure == .authentication { return .login(client) }
        if !connected { return .connect }
        return failure == nil || failure == .expired ? .refresh : .retry
    }
}

extension Machine {
    func planAction(_ id: PlanID) -> PlanAction {
        let plan = plans[id]
        let connected = plan?.provider.origin == .live
        if plan?.task != nil { return .busy(L10n.text("读取中…", "Reading…")) }
        switch id {
        case .antigravity:
            if let setup = antigravitySetup { return .busy(setup.title) }
            let custom = ProcessInfo.processInfo.environment["AGY_CLI_PATH"] != nil
            return .antigravity(
                client: PlanTransport.antigravityClient, installer: custom ? nil : AntigravitySetup.homebrew,
                connected: connected, failure: plan?.failure)
        case .vercel:
            if plan?.failure == .authentication || (!connected && (gatewayKey ?? "").isEmpty) { return .key }
        case .codex:
            if !PlanTransport.codexAvailable { return .missingCodex }
        }
        if !connected { return .connect }
        return plan?.failure == nil ? .refresh : .retry
    }
}
