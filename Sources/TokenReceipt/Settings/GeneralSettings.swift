import ReceiptCore
import ServiceManagement
import SwiftUI

extension SettingsView {
    var printSettings: some View {
        Form {
            Section(L10n.text("外观", "Appearance")) {
                Picker(
                    L10n.text("小票风格", "Paper"), selection: model.preference(\.roll, then: machine.redrawPaper)
                ) {
                    ForEach(Roll.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker(
                    L10n.text("机身", "Printer"),
                    selection: model.preference(\.skin) {
                        machine.scene.head.skin = machine.prefs.skin
                        machine.scene.redrawHead()
                    }
                ) {
                    ForEach(Skin.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle(
                    Item.footer.title,
                    isOn: Binding(
                        get: { machine.prefs.items.contains(.footer) },
                        set: { on in
                            if on {
                                machine.prefs.items.insert(.footer)
                            } else {
                                machine.prefs.items.remove(.footer)
                            }
                            machine.redrawPaper()
                        }))
            }
            Section(L10n.text("打印", "Printing")) {
                Toggle(
                    L10n.text("打印音效", "Printer sounds"),
                    isOn: model.preference(\.sound) {
                        if !machine.prefs.sound { machine.scene.stopSound() }
                    })
                Picker(L10n.text("撕票后", "After tearing"), selection: model.preference(\.destination)) {
                    ForEach(Destination.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if machine.prefs.destination != .copy {
                    HStack {
                        Button(L10n.text("校准下载位置…", "Calibrate Downloads…")) { machine.calibrate() }
                        if machine.prefs.calibration != nil {
                            Button(L10n.text("恢复自动定位", "Detect automatically")) {
                                machine.prefs.calibration = nil
                                machine.landing.manual = nil
                            }
                        }
                    }.disabled(machine.calibrator != nil)
                }
            }
            Section(L10n.text("热敏打印机 (X6)", "Thermal Printer (X6)")) {
                let printer = machine.thermalPrinter
                LabeledContent(L10n.text("当前设备", "Device")) {
                    Text(printer.displayName).foregroundStyle(
                        printer.hasSavedPrinter ? .primary : .secondary)
                }
                HStack {
                    Button(L10n.text("搜索 / 切换…", "Find / switch…")) { printer.openPicker() }
                        .disabled(printer.isBusy)
                    if printer.hasSavedPrinter {
                        Button(L10n.text("忘记打印机", "Forget")) { printer.forgetPrinter() }
                            .disabled(printer.isBusy)
                    }
                }
                Picker(
                    L10n.text("打印浓度", "Print density"),
                    selection: model.preference(\.thermalDensity)
                ) {
                    ForEach(X6Protocol.Density.allCases, id: \.self) { Text($0.title).tag($0) }
                }.disabled(printer.isBusy)
                Toggle(
                    L10n.text("撕票时同时用 X6 打印", "Also print on X6 when tearing"),
                    isOn: model.preference(\.thermalPrintOnTear))
                HStack {
                    if printer.isBusy {
                        Button(
                            printer.isPaused
                                ? L10n.text("继续打印", "Resume") : L10n.text("暂停打印", "Pause")
                        ) { printer.togglePause() }
                        Button(L10n.text("取消打印", "Cancel")) { printer.cancel() }
                    } else {
                        Button(L10n.text("打印当前小票", "Print receipt")) { printer.printCurrentReceipt() }
                            .disabled(machine.printablePaperForThermal == nil)
                        Button(L10n.text("测试走纸", "Test feed")) { printer.testFeed() }
                    }
                }
            }
        }.formStyle(.grouped)
    }

    var generalSettings: some View {
        Form {
            Section(L10n.text("应用", "Application")) {
                Picker(
                    L10n.text("语言", "Language"),
                    selection: Binding(
                        get: { L10n.language }, set: { machine.applyLanguage($0) })
                ) {
                    ForEach(Language.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle(
                    L10n.text("菜单栏显示读数", "Show reading in menu bar"),
                    isOn: Binding(
                        get: { machine.prefs.mode != .icon },
                        set: { on in
                            machine.prefs.mode = on ? .today : .icon
                            machine.updateStatus()
                        }))
                Toggle(L10n.text("保持展开", "Keep open"), isOn: model.preference(\.pinned))
                if machine.releaseEnabled {
                    Toggle(
                        L10n.text("登录时启动", "Launch at login"),
                        isOn: Binding(
                            get: { SMAppService.mainApp.status == .enabled },
                            set: { machine.setLaunchAtLogin($0) }))
                }
            }
            Section {
                Picker(
                    L10n.text("检查间隔", "Refresh interval"),
                    selection: model.preference(\.minutes, then: machine.wake)
                ) {
                    ForEach(Preferences.intervals, id: \.self) {
                        Text(L10n.text("\($0) 分钟", "\($0) min")).tag($0)
                    }
                }
                Picker(
                    L10n.text("低额度提醒", "Low quota alert"),
                    selection: model.preference(\.lowQuota) {
                        for connection in machine.plans.all { connection.pendingWarning = nil }
                        machine.updateStatus()
                    }
                ) {
                    ForEach(Preferences.thresholds, id: \.self) { level in
                        Text(
                            level == 0 ? L10n.text("关闭", "Off") : L10n.text("剩余 \(level)%", "\(level)% left")
                        ).tag(level)
                    }
                }
            } header: {
                Text(L10n.text("刷新与提醒", "Refresh & Alerts"))
            } footer: {
                Text(
                    L10n.text(
                        "Antigravity 仅在接入、手动刷新和打表起止时读取。提醒适用于自动刷新的百分比额度。",
                        "Antigravity reads only on connection, manual refresh and meter start or finish. Alerts require auto-refreshed percentages."
                    ))
            }
            Section(L10n.text("版本与更新", "Version & Updates")) {
                if machine.releaseEnabled {
                    Toggle(
                        L10n.text("每天自动检查更新", "Check for updates daily"),
                        isOn: model.preference(\.auto) {
                            if machine.prefs.auto {
                                machine.updates.due()
                            } else {
                                machine.updates.cancelAutomatic()
                            }
                        })
                    if machine.prefs.auto {
                        Toggle(
                            L10n.text("空闲时自动安装并重启", "Install and restart when idle"),
                            isOn: model.preference(\.installWhenIdle) {
                                if machine.prefs.installWhenIdle {
                                    machine.updates.installOfferedWhenIdle()
                                } else if machine.updates.installing {
                                    machine.updates.cancelAutomatic()
                                }
                            })
                    }
                }
                HStack {
                    if machine.updates.available == nil {
                        Button(machine.updateTitle) { machine.updateClicked() }.disabled(!machine.canUpdate)
                    } else if let version = machine.updates.config?.version {
                        Text(L10n.text("当前版本 ", "Installed version ") + version)
                    }
                    Spacer()
                    if let license = Bundle.main.url(forResource: "LICENSE", withExtension: "txt") {
                        Button(L10n.text("开源许可", "Licenses")) { NSWorkspace.shared.open(license) }
                    }
                }
            }
            if let project = machine.publicHelp {
                Section(L10n.text("说明与反馈", "Help & Feedback")) {
                    Link(project.absoluteString, destination: project)
                    HStack {
                        Link(
                            L10n.text("更新记录", "Release notes"),
                            destination: project.appendingPathComponent("releases"))
                        Spacer()
                        Link(
                            L10n.text("提交反馈", "Report an issue"),
                            destination: project.appendingPathComponent("issues/new"))
                    }
                }
            }
        }.formStyle(.grouped)
    }
}

extension Machine {
    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        defer { settingsWindow?.refresh() }
        do {
            if !enabled {
                try service.unregister()
            } else if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else if service.status != .enabled {
                try service.register()
            }
        } catch {
            alert(
                L10n.text("无法设置登录项", "Could not set login item"),
                L10n.text("请移入“应用程序”目录后重试。", "Move the app to Applications and try again. ")
                    + error.localizedDescription)
        }
    }
}
