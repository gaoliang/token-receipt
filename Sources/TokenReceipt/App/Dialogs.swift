import AppKit
import ReceiptCore

extension Machine {
    func modal(_ prompt: NSAlert, _ input: NSTextField? = nil) -> NSApplication.ModalResponse {
        withModal {
            prompt.window.isMovableByWindowBackground = true
            prompt.window.level = .floating
            if let input {
                prompt.accessoryView = input
                prompt.layout()
                prompt.window.initialFirstResponder = input
            }
            let response = prompt.runModal()
            if response == .alertFirstButtonReturn { input?.validateEditing() }
            return response
        }
    }

    func withModal<T>(_ action: () -> T) -> T {
        interact()
        let restore = visible
        dialogDepth += 1
        if restore {
            panel.orderOut(nil)
            status.button?.highlight(false)
        }
        defer {
            dialogDepth -= 1
            if restore && dialogDepth == 0 && visible {
                resize()
                if let settingsWindow {
                    panel.order(.below, relativeTo: settingsWindow.windowNumber)
                    settingsWindow.makeKeyAndOrderFront(nil)
                } else {
                    panel.makeKeyAndOrderFront(nil)
                }
                status.button?.highlight(true)
                settled()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        return action()
    }

    func alert(_ title: String, _ details: String) {
        let prompt = NSAlert()
        prompt.messageText = title
        prompt.informativeText = details
        prompt.addButton(withTitle: L10n.text("好", "OK"))
        _ = modal(prompt)
    }

    var helpTitle: String {
        let title = L10n.text("说明与反馈", "Help & Feedback")
        return publicHelp == nil ? title : title + " · GitHub"
    }

    func help() {
        if let url = publicHelp, NSWorkspace.shared.open(url) { return }
        let local = asset(L10n.text("Help.txt", "Help.en.txt")).flatMap {
            try? String(contentsOf: $0, encoding: .utf8)
        }
        alert(
            L10n.text("Token 小票 · Token Receipt", "Token Receipt"),
            local
                ?? L10n.text(
                    "点「接入」选择来源。点小票复制，下拉撕票。", "Press Connect to select a source. Click to copy, pull to tear.")
        )
    }

    func customAlert(_ mode: Int, _ value: Int) {
        let maxValue = mode == 1 ? 1_000_000 : 100
        let field = NSTextField(frame: boxRect(0, 0, 260, 25))
        field.stringValue = String(value)
        let prompt = NSAlert()
        prompt.messageText =
            mode == 1
            ? L10n.text("本月每用多少美元打一次小票？", "How many dollars between receipts?")
            : L10n.text("本月每用多少百分比打一次小票？", "How many percent between receipts?")
        prompt.informativeText = L10n.text(
            "输入 1 至 \(maxValue) 的整数。从当前档位开始，不补打历史。",
            "Enter an integer from 1 to \(maxValue). Only new crossings will print.")
        prompt.addButton(withTitle: L10n.text("保存", "Save"))
        prompt.addButton(withTitle: L10n.text("取消", "Cancel")).keyEquivalent = "\u{1b}"
        if modal(prompt, field) == .alertFirstButtonReturn {
            guard let number = Int(field.stringValue), (1...maxValue).contains(number) else {
                alert(
                    L10n.text("未修改提醒", "Alert unchanged"),
                    L10n.text("请输入 1 至 \(maxValue) 的整数。", "Enter an integer from 1 to \(maxValue)."))
                return
            }
            setAlert(mode, number)
        }
    }

    func calibrate() {
        guard let screen = panel.screen ?? NSScreen.main else { return }
        calibrator = Calibration(screen) { [weak self] point in
            if let point {
                self?.landing.manual = point
                self?.prefs.calibration = point
            }
            self?.calibrator = nil
            self?.settingsWindow?.refresh()
        }
    }
}

@MainActor final class Calibration {
    let window = PrinterPanel(
        contentRect: boxRect(0, 0, 366, 82), styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
    let label = NSTextField(
        wrappingLabelWithString: L10n.text(
            "将鼠标悬停在 Dock 的下载图标上\n按空格记录位置，按 Esc 取消",
            "Hover over Downloads in the Dock.\nPress Space to save or Esc to cancel."))
    var monitor: Any?
    var timeout: Timer?
    var finish: (DockPosition?) -> Void

    init(_ screen: NSScreen, _ finish: @escaping (DockPosition?) -> Void) {
        self.finish = finish
        let view = NSVisualEffectView(frame: window.contentView!.bounds)
        view.material = .popover
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 14
        view.layer?.masksToBounds = true
        label.frame = boxRect(12, 13, 342, 50)
        label.alignment = .center
        label.font = .systemFont(ofSize: 14, weight: .medium)
        view.addSubview(label)
        window.contentView = view
        window.backgroundColor = .clear
        window.isOpaque = false
        window.level = .popUpMenu
        window.setFrameOrigin(pt(screen.visibleFrame.midX - 183, screen.visibleFrame.midY - 41))
        window.makeKeyAndOrderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let consumed = MainActor.assumeIsolated {
                guard let self else { return false }
                if e.keyCode == 53 {
                    self.close(nil)
                    return true
                }
                if e.keyCode == 49 {
                    let cursor = NSEvent.mouseLocation
                    if let value = NSScreen.screens.compactMap({ Geometry($0).capture(cursor) }).first {
                        self.label.stringValue = L10n.text("下载位置已记录", "Downloads position saved")
                        self.timeout?.invalidate()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { self.close(value) }
                    } else {
                        self.label.stringValue = L10n.text(
                            "请移到 Dock 所在屏幕边缘，再按空格。", "Move to the edge with the Dock and press Space.")
                    }
                    return true
                }
                return false
            }
            return consumed ? nil : e
        }
        timeout = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(nil) }
        }
    }

    func close(_ value: DockPosition?) {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        timeout?.invalidate()
        window.orderOut(nil)
        finish(value)
    }
}
