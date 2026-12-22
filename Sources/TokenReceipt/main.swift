import AppKit
import ReceiptCore
import ReleaseKit

let args = CommandLine.arguments

func argument(_ key: String) -> String? {
    guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
    return args[i + 1]
}
L10n.language = argument("--language").flatMap(Language.init(rawValue:)) ?? .system
if let name = argument("--check-plan") {
    guard let id = PlanID(rawValue: name) else { exit(2) }
    Task {
        do {
            let key = id == .vercel ? ProcessInfo.processInfo.environment["AI_GATEWAY_API_KEY"] : nil
            let provider =
                args.contains("--demo") ? PlanProvider.sample(id) : PlanTransport.provider(id, key: key)
            let result = try await provider.snapshot(Query(provider.scope, Date(), [.plans]))
            print(id.title, provider.origin.title, L10n.text("窗口数", "windows"), result.windows.count)
            if let activity = result.accountActivity {
                print(
                    L10n.text("最近一周有记录的天数", "Reported days in week"), activity.days.compactMap(\.tokens).count
                )
            }
            exit(0)
        } catch {
            print(id.title, (error as? PlanError ?? .unavailable).message)
            exit(1)
        }
    }
    dispatchMain()
}
if args.contains("--install-verified") {
    do {
        try installFromCLI()
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        // Only signal a retry to npm after the original app is safely restored.
        if (error as? ReleaseError)?.reason == .launchRolledBack { exit(EX_UNAVAILABLE) }
        exit(1)
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let machine = MainActor.assumeIsolated { Machine() }
app.delegate = machine
app.run()
