import AppKit
import ReceiptCore
import SwiftUI

extension Machine {
    func openSettings() {
        if demo {
            openMenu(false)
            return
        }
        guard dialogDepth == 0, menuDepth == 0, !scene.busy else { return }
        interact()
        scene.commit()
        let window = settingsWindow ?? ReceiptSettingsWindow(self)
        settingsWindow = window
        if needsSetup || scene.head.main == .settings { window.model.page = .data }
        // A floating printer must never obscure a control on smaller screens.
        panel.level = .normal
        window.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor final class ReceiptSettingsWindow: NSWindow {
    static var caption: String { L10n.text("小票设置", "Receipt Settings") }
    let model: ReceiptSettings

    init(_ machine: Machine) {
        model = ReceiptSettings(machine)
        let printer = machine.panel
        let screen = printer.screen ?? machine.status.button?.window?.screen ?? NSScreen.main
        let area = screen?.visibleFrame ?? printer.frame
        let preferredHeight: CGFloat = machine.hasAgents ? 672 : 556
        let size = NSSize(width: 556, height: min(preferredHeight, area.height - 48))
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        contentMinSize = NSSize(width: 488, height: 380)
        let host = NSHostingView(rootView: SettingsView(model: model))
        host.sizingOptions = []
        contentView = host
        title = Self.caption
        let gap: CGFloat = 12
        let left = printer.frame.minX - frame.width - gap
        let right = printer.frame.maxX + gap
        var x = area.midX - frame.width / 2
        if machine.visible {
            if left >= area.minX { x = left } else if right + frame.width <= area.maxX { x = right }
        }
        setFrameOrigin(NSPoint(x: x.rounded(), y: (area.midY - frame.height / 2).rounded()))
    }

    func refresh() {
        title = Self.caption
        model.objectWillChange.send()
    }

    override func close() {
        let machine = model.machine
        if machine.settingsWindow === self {
            machine.settingsWindow = nil
            machine.panel.level = .popUpMenu
            if machine.visible { machine.panel.makeKeyAndOrderFront(nil) }
        }
        super.close()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            performClose(nil)
            return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "w": performClose(nil)
            case "q": NSApp.terminate(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor final class ReceiptSettings: ObservableObject {
    enum Page: CaseIterable {
        case data, paper, general
        var title: String {
            switch self {
            case .data: return L10n.text("数据与图表", "Data & Charts")
            case .paper: return L10n.text("外观与打印", "Printing")
            case .general: return L10n.text("通用", "General")
            }
        }
    }

    @Published var page = Page.data
    unowned let machine: Machine

    init(_ machine: Machine) { self.machine = machine }

    func preference<T>(_ path: WritableKeyPath<Preferences, T>, then apply: @escaping () -> Void = {})
        -> Binding<T>
    {
        Binding(
            get: { self.machine.prefs[keyPath: path] },
            set: {
                self.machine.prefs[keyPath: path] = $0
                apply()
            })
    }

    func display<T>(_ path: WritableKeyPath<OverviewDisplay, T>) -> Binding<T> {
        Binding(
            get: { self.machine.prefs.display[keyPath: path] },
            set: { value in self.machine.changeDisplay { $0[keyPath: path] = value } })
    }

    func section(_ section: OverviewSection) -> Binding<Bool> {
        selection(section, in: \.sections)
    }

    func chart(_ chart: OverviewChart) -> Binding<Bool> {
        selection(chart, in: \.charts)
    }

    private func selection<T>(_ key: T, in path: WritableKeyPath<OverviewDisplay, Set<T>>) -> Binding<Bool> {
        Binding(
            get: { self.machine.prefs.display[keyPath: path].contains(key) },
            set: { on in
                self.machine.changeDisplay { display in
                    if on { display[keyPath: path].insert(key) } else { display[keyPath: path].remove(key) }
                }
            })
    }
}

@MainActor struct SettingsView: View {
    @ObservedObject var model: ReceiptSettings
    var machine: Machine { model.machine }

    var body: some View {
        VStack(spacing: 0) {
            Picker(ReceiptSettingsWindow.caption, selection: $model.page) {
                ForEach(ReceiptSettings.Page.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .padding(.vertical, 14)
            Divider()
            if machine.updates.available != nil {
                Button(action: machine.updateClicked) {
                    Label(machine.updateTitle, systemImage: "arrow.down.circle.fill").frame(
                        maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(!machine.canUpdate)
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }
            switch model.page {
            case .data: dataSettings
            case .paper: printSettings
            case .general: generalSettings
            }
            Divider()
            HStack {
                if let website = machine.website {
                    Link(L10n.text("产品官网", "Website"), destination: website).help(website.absoluteString)
                }
                Button(machine.helpTitle) { machine.help() }
                    .buttonStyle(.link)
                    .help(machine.publicHelp?.absoluteString ?? machine.helpTitle)
                Spacer()
                ViewThatFits {
                    Text(L10n.text("更改自动保存", "Changes save automatically"))
                    Text(L10n.text("自动保存", "Autosave"))
                    Color.clear.frame(width: 0, height: 0)
                }.foregroundStyle(.secondary).font(.callout)
                Button(L10n.text("完成", "Done")) { machine.settingsWindow?.performClose(nil) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.locale, Locale(identifier: L10n.isEnglish ? "en" : "zh-Hans"))
    }
}
