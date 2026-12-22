import AppKit
import QuartzCore
import ReceiptCore

enum CheckFailed: Error { case mismatch(String) }

func check(_ value: Bool, _ what: String) throws {
    if !value { throw CheckFailed.mismatch(what) }
    print("✓", what)
}

func pause(_ seconds: Double) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

extension Machine {
    func smoke() {
        Task { @MainActor in
            let status: Int32
            do {
                if demo {
                    try await exercise()
                } else {
                    try await exerciseOnboarding()
                }
                print("SMOKE OK")
                status = 0
            } catch {
                print("SMOKE FAILED", error)
                status = 1
            }
            prefsStore.removePersistentDomain(forName: testDomain)
            if let p = exporter.board as? Paste { p.board.releaseGlobally() }
            try? FileManager.default.removeItem(at: temporary)
            exit(status)
        }
    }

    func exercise() async throws {
        let view = scene
        let r = view.renderer
        r.measure = true
        show()
        // A second launch can race the previous process relinquishing keyboard focus.
        // Observe the transition without repeatedly activating the app.
        let focusDeadline = CACurrentMediaTime() + 1.25
        while !panel.isKeyWindow && CACurrentMediaTime() < focusDeadline {
            try await pause(0.02)
        }
        let receivedFocus = panel.isKeyWindow
        try await pause(0.15)
        print(
            "panel", panel.frame, "status", status.button?.window?.frame as Any, "metal", r.metal != nil,
            "Hz", panel.screen?.maximumFramesPerSecond ?? 0, "scale", panel.backingScaleFactor)
        let isGPU = r.metal != nil
        try check(
            panel.isVisible && panel.canBecomeKey && panel.firstResponder === scene
                && !panel.isOpaque && !panel.hasShadow && status.button?.window != nil, "原生状态项与透明面板")
        // A locked console can display the panel without granting focus.
        // Still run the independent interaction checks before reporting it.
        let manualFocus = receivedFocus || panel.isKeyWindow
        try await pause(1.7)
        try check(view.state == .resting && !view.tickActive, "出纸停止逐帧工作")
        #if DEBUG
            if args.contains("--capture"),
                let image = CGWindowListCreateImage(
                    .null, .optionIncludingWindow, CGWindowID(panel.windowNumber), .boundsIgnoreFraming)
            {
                try png(image)?.write(to: URL(fileURLWithPath: ".build/panel.png"))
            }
        #endif
        func event(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
            let e = NSEvent.mouseEvent(
                with: type, location: view.convert(pt(x, y), to: nil), modifierFlags: [],
                timestamp: CACurrentMediaTime(), windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: e)
            case .leftMouseDragged: view.mouseDragged(with: e)
            default: view.mouseUp(with: e)
            }
        }
        let board = (exporter.board as! Paste).board
        let count = board.changeCount
        event(.leftMouseDown, 198, 671)
        event(.leftMouseDragged, 158, 677)
        try check((view.grip?.pose.dragX ?? 0) < -20, "向左拖")
        event(.leftMouseDragged, 158, 724)
        try check(view.grip?.shouldTear == true, "拖过撕票阈值")
        event(.leftMouseDragged, 234, 686)
        try check((view.grip?.pose.dragX ?? 0) > 20 && view.grip?.shouldTear == false, "反向收手取消撕票")
        event(.leftMouseUp, 234, 686)
        try await pause(0.45)
        try check(view.state == .resting && board.changeCount == count, "小幅摇晃回弹，无复制")
        let files = try FileManager.default.contentsOfDirectory(atPath: temporary.path)
        try check(files.isEmpty, "回弹无文件")

        // A completed poll must not change what the user clicked to copy.
        guard let firstPaper = view.paper, case .daily(var refreshed, _) = firstPaper.body,
            let originalPNG = await exporter.pending?.value
        else { throw CheckFailed.mismatch("复制前的小票") }
        refreshed.revision += "-updated"
        refreshed.day = (refreshed.day ?? 0) + 1
        event(.leftMouseDown, 198, 671)
        pendingSnapshot = refreshed
        event(.leftMouseUp, 198, 671)
        let copyDeadline = CACurrentMediaTime() + 2
        while exporter.busy && CACurrentMediaTime() < copyDeadline { try await pause(0.01) }
        try check(!exporter.busy && board.data(forType: .png) == originalPNG, "点击复制按下时的原件")
        try check(view.paper?.version != firstPaper.version && pendingSnapshot == nil, "复制后更新显示版本")
        guard let updatedPNG = await exporter.pending?.value else { throw CheckFailed.mismatch("刷新后的小票") }
        try check(updatedPNG != originalPNG, "刷新后导出内容已更新")

        event(.leftMouseDown, 304, 752)
        event(.leftMouseDragged, 342, 809)
        event(.leftMouseDragged, 247, 812)
        try check((view.grip?.pose.dragX ?? 0) < 0 && view.grip?.shouldTear == true, "快速反向拖动仍可撕票")
        event(.leftMouseUp, 247, 812)
        try await pause(0.35)
        try check(view.flight?.window.ignoresMouseEvents == true && view.state == .flying, "0.35 s 飞行层穿透")
        try await pause(0.79)
        try check(view.flight == nil && view.paper == nil && !view.tickActive, "1.14 s 清理飞行层")
        let dir = try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)
        guard let url = dir.first else { throw CheckFailed.mismatch("撕票没有生成文件") }
        let data = try Data(contentsOf: url)
        try check(board.data(forType: .png) == data && data == updatedPNG && dir.count == 1, "复制与下载均为刷新后的原图")
        let rep = NSBitmapImageRep(data: data)!
        try check(
            rep.pixelsWide == 906 && rep.pixelsHigh == 2280 && rep.colorAt(x: 0, y: 0)!.alphaComponent == 0,
            "三倍导出与透明角")
        let first = try writeDownload(data, temporary, golden)
        let second = try writeDownload(data, temporary, golden)
        try check(first != second && second.lastPathComponent.contains("-2"), "同秒冲突")
        // A regular file makes a deterministic, unwritable destination even when running as root.
        let invalid = Exporter(Paste(board), url)
        guard let sample = daily else { throw CheckFailed.mismatch("没有日常票") }
        invalid.prepare(sample)
        func attempt(_ destination: Destination) async -> ResultSlip {
            await withCheckedContinuation { continuation in
                invalid.exportReceipt(sample, destination, tear: false) { continuation.resume(returning: $0) }
            }
        }
        let failed = await attempt(.file)
        try check(!failed.success && !failed.error.isEmpty, "下载失败保留票")
        let partial = await attempt(.both)
        try check(partial.copied && partial.file == nil && !partial.error.isEmpty, "下载失败仍可单独复制")
        if isGPU || args.contains("--cpu") {
            for key in ["feed", "tear"] {
                let list = r.intervals[key] ?? []
                let gaps = zip(list.dropFirst(), list).map { ($0 - $1) * 1000 }.sorted()
                try check(gaps.count > 10, "已采集 " + key + (isGPU ? " presentedTime" : " CPU 图层提交时间"))
                print(
                    String(
                        format: "%@ n=%d median=%.2fms p95=%.2fms max=%.2fms >18ms=%d", key, gaps.count,
                        gaps[gaps.count / 2], gaps[Int(Double(gaps.count) * 0.95)], gaps.last!,
                        gaps.filter { $0 > 18 }.count))
            }
        }
        r.measure = false
        prefs.items.remove(.tools)
        redrawPaper()
        try check(view.state == .torn && view.paper == nil, "切换明细不复活日常票")
        prefs.items = Item.normal
        forceReduced = true
        hide()
        ledger.clock = MockClock(boarding)
        ledger.reset()
        func press(_ key: Key) {
            let hit = key.hit
            event(.leftMouseDown, hit.midX, hit.midY)
            event(.leftMouseUp, hit.midX, hit.midY)
        }
        func select(_ identifier: String) throws {
            let m = makeMenu()
            guard let command = m.items.first(where: { $0.identifier?.rawValue == identifier }),
                command.isEnabled, let action = command.action,
                NSApp.sendAction(action, to: command.target, from: command)
            else {
                throw CheckFailed.mismatch(identifier)
            }
        }
        try select("startMeter")
        try await pause(0.12)
        try check(!visible && running && !dot.isHidden, "右键菜单开表，面板保持关闭")
        show()
        try await pause(0.3)
        let base = view.paper?.id
        press(.flag)
        try check(view.head.drawer == 158 && base != nil, "查看本趟")
        view.edit()
        try await pause(0.08)
        view.name.currentEditor()?.string = " 搜索改版 "
        view.commit()
        press(.fold)
        try check(view.head.drawer == 0 && view.paper?.id == base && ride?.name == "搜索改版", "折叠保留日常票与任务名")
        advanceClock()
        try await pause(0.3)
        try check(view.head.dial?.price == "$3.27" && view.head.dial?.duration == "42:18", "快进后计价屏与账本相符")
        press(.display)
        press(.finish)
        finishMeter()
        try await pause(0.35)
        try check(
            view.paper?.body.taxi == true && !running && dot.isHidden && lastTrip?.total == 3.27
                && view.paper?.height == 354, "机身结单一次")
        let original = view.paper?.version
        prefs.items.remove(.activity)
        redrawPaper()
        try check(
            view.paper?.height == 331 && view.paper?.version != original
                && view.paper?.summary.contains("1280000") == false, "关闭计数使导出失效")
        prefs.items.insert(.activity)
        redrawPaper()
        prefs.destination = .copy
        event(.leftMouseDown, 85, 342)
        event(.leftMouseDragged, 50, 390)
        event(.leftMouseUp, 50, 390)
        try await pause(0.45)
        try check(
            view.paper?.body.taxi == false && view.flight == nil && view.state == .resting, "减少动态效果，撕行程票回日常")
        ledger.clock = MockClock(boarding)
        press(.flag)
        try await pause(0.09)
        try check(ride?.name.isEmpty == true && view.head.dial?.price == "$0.00", "机身开始新一趟")
        hide()
        advanceClock()
        try await pause(0.1)
        try select("finishMeter")
        let settlementDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while (ride != nil || finishing || view.paper?.body.taxi != true)
            && ContinuousClock.now < settlementDeadline
        {
            try await pause(0.02)
        }
        try check(visible && view.paper?.body.taxi == true && lastTrip?.total == 3.27, "面板收起后菜单结单")
        press(.main)
        try await pause(0.25)
        let contested = view.paper?.id
        event(.leftMouseDown, 100, 520)
        event(.leftMouseUp, 120, 580)
        board.clearContents()
        board.setString("preserve", forType: .string)
        try await pause(0.15)
        try check(view.paper?.id == contested && board.string(forType: .string) == "preserve", "剪贴板冲突取消撕票")
        change(.offline)
        guard case .daily(_, let mark) = view.paper?.body else { throw CheckFailed.mismatch("离线存根") }
        try check(mark == .stub, "离线存根")
        change(.failure)
        try check(view.paper?.height == 148, "等待读数")
        try await pause(1.05)
        try check(view.paper?.height == 248 && view.head.main == .retry, "模拟失败短票")
        press(.main)
        try await pause(0.35)
        try check(view.paper?.body.printable == true, "重试恢复")
        change(.noQuota)
        try await pause(0.3)
        try check(latest?.day != nil && latest?.quota == nil, "无额度")
        change(.threshold)
        try await pause(0.3)
        try check(latest?.month == 99.99, "临界基线")
        advanceClock()
        try await pause(0.35)
        try check(latest?.month == 100 && view.message.contains("$100"), "一步跨档")
        try exerciseCustomReminder()
        try exerciseSecureInput()
        try check(!releaseEnabled && updates.readiness(automatic: true) == .wait, "开发版离线，面板打开时延后自动安装")
        view.exportReceipt(.file, explicit: true)
        hide()
        try await pause(0.35)
        let exported = try FileManager.default.contentsOfDirectory(atPath: temporary.path)
        try check(exported.count == 4 && updates.readiness(automatic: true) == .proceed, "收起后完成显式保存，恢复空闲")
        menuDepth += 1
        try check(updates.readiness(automatic: true) == .wait, "菜单打开时等待")
        menuDepth -= 1
        prefs.auto = false
        try check(updates.readiness(automatic: true) == .cancel, "关闭自动更新终止等待")
        prefs.auto = true
        ledger.configure(.standard, boarding, prefs.plan)
        ledger.providerFactory = { _, _ in SlowDetails() }
        startMeter()
        try check(
            updates.readiness(automatic: true) == .cancel && updates.readiness(automatic: false) == .wait,
            "打表取消自动安装，延后手动安装")
        try await pause(0.24)
        ledger.clock.jump(0.24)
        finishMeter()
        try await pause(0.85)
        try check(lastTrip?.total == 3 && lastTrip?.tools?.first?.day == 3, "0.24 秒短行程，明细延迟 0.6 秒仍结算 $3.00")
        hide()
        try await exerciseRecovery()
        try check(
            !visible && !view.tickActive && view.dotTimer == nil && panel.childWindows?.isEmpty != false,
            "关闭面板无残留")
        try exerciseLanguages()
        try await exercisePlans()
        try check(manualFocus, "手动打开收到键盘焦点")
    }

    private func exerciseLanguages() throws {
        let previous = L10n.language
        defer { L10n.language = previous }
        L10n.language = .simplifiedChinese
        let encoded = try JSONEncoder().encode(Preferences())
        let chinese = Paper(.daily(.example, .golden), Item.all)
        try check(chinese.summary.contains("今日合计") && PrimaryAction.back.title == "返回", "中文票面与按钮")
        L10n.language = .english
        let english = Paper(.daily(.example, .golden), Item.all)
        try check(
            english.height == chinese.height && english.summary.contains("Today")
                && english.tips.contains { $0.label.contains("Today") }, "英文票面与热区")
        var partial = UsageSnapshot.example
        partial.months = [.amount(1), .amount(2)]
        let chart = Paper(.daily(partial, .golden), [.months])
        let months = chart.tips.map { String($0.label.prefix(7)) }
        try check(months == ["2026/11", "2026/12"], "不足六个月的图表仍以本月结束")
        let corners = english.surface.projected(boxRect(0, 0, 302, english.height), slot: 64)
        try check(corners.width > 0 && corners.height > 0 && corners.minY == 64, "边界命中投影")
        try check(PrimaryAction.back.title == "Back" && !PrimaryAction.loading.enabled, "英文按钮与禁用状态")
        let decoded = try JSONDecoder().decode(Preferences.self, from: encoded)
        try check(
            decoded.skin == .ivory && decoded.roll == .warm && decoded.destination == .both
                && decoded.skin.title == "Porcelain" && decoded.destination.title == "Copy and save",
            "语言切换保留已存偏好")
        let legacy = Data(
            #"{"skin":"海盐青","roll":"便利店白","destination":"复制图片","items":["今日合计"],"sound":false}"#.utf8)
        let migrated = try JSONDecoder().decode(Preferences.self, from: legacy)
        try check(
            migrated.skin == .sea && migrated.roll == .white && migrated.destination == .copy
                && migrated.items == [.day] && !migrated.sound, "兼容旧版中文偏好")
        let saved = try JSONEncoder().encode(migrated)
        let keys = try JSONSerialization.jsonObject(with: saved) as? [String: Any]
        try check(
            keys?["skin"] as? String == "sea" && keys?["items"] as? [String] == ["day"],
            "重新保存使用稳定标识")
        let loading = Paper(.loading)
        try check(loading.summary == "Loading usage" && !loading.body.printable, "英文等待读数")
        if scene.renderer.gpu != nil {
            try exerciseBusyRenderer(loading)
        }
    }

    private func exerciseBusyRenderer(_ paper: Paper) throws {
        // An isolated renderer starts on slot zero. Holding it simulates a
        // delayed GPU without introducing timing assumptions into this test.
        let renderer = Renderer(cpu: false)
        renderer.load(paper)
        guard let slot = renderer.gpu?.slots.first?.1, slot.wait(timeout: .now()) == .success else {
            throw CheckFailed.mismatch("准备 GPU 忙碌测试")
        }
        defer { slot.signal() }
        renderer.draw(rest)
        try check(
            renderer.metal?.isHidden == true && renderer.host.contents != nil,
            "GPU 忙碌时仍显示最终静态帧")
    }

    private func exerciseCustomReminder() throws {
        let previous = prefs.dollars
        var editable = false
        let cancel = Timer(timeInterval: 0.25, repeats: false) { _ in
            MainActor.assumeIsolated {
                if let window = NSApp.modalWindow, window.isVisible, window.isMovableByWindowBackground,
                    let editor = window.firstResponder as? NSTextView
                {
                    editor.string = "225"
                    editable = editor.string == "225"
                }
                NSApp.stopModal(withCode: .alertSecondButtonReturn)
            }
        }
        RunLoop.main.add(cancel, forMode: .modalPanel)
        customAlert(1, previous)
        try check(
            editable && prefs.dollars == previous && panel.isVisible && dialogDepth == 0, "自定义提醒前置、编辑、取消后恢复面板"
        )
    }

    private func exerciseSecureInput() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let replacement = "example-for-input-test"
        board.clearContents()
        try check(board.setString(replacement, forType: .string), "安全输入使用独立剪贴板")

        let prompt = NSAlert()
        prompt.messageText = "Secure input test"
        prompt.addButton(withTitle: "OK")
        let field = SecureInputField(frame: boxRect(0, 0, 280, 25))
        field.stringValue = "replace"
        defer { field.stringValue = "" }
        var pasted = false
        field.pasteSelection = { editor in
            pasted = editor.readSelection(from: board, type: .string)
        }
        var selected = false
        let exercise = Timer(timeInterval: 0.25, repeats: false) { _ in
            MainActor.assumeIsolated {
                defer { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
                guard let window = NSApp.modalWindow,
                    let editor = field.currentEditor() as? NSTextView, window.firstResponder === editor
                else { return }
                func command(_ character: String, _ key: UInt16) -> NSEvent? {
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: .command,
                        timestamp: CACurrentMediaTime(), windowNumber: window.windowNumber, context: nil,
                        characters: character, charactersIgnoringModifiers: character,
                        isARepeat: false, keyCode: key)
                }
                editor.setSelectedRange(NSRange(location: 0, length: 0))
                guard let selectAll = command("a", 0), let paste = command("v", 9) else { return }
                selected =
                    window.performKeyEquivalent(with: selectAll)
                    && editor.selectedRange() == NSRange(location: 0, length: editor.string.utf16.count)
                // Dispatch directly so even a failed shortcut cannot fall back to the general pasteboard.
                _ = field.performKeyEquivalent(with: paste)
            }
        }
        RunLoop.main.add(exercise, forMode: .modalPanel)
        defer { exercise.invalidate() }
        let response = modal(prompt, field)
        try check(selected, "密钥输入框获得焦点并响应 ⌘A")
        try check(
            pasted && response == .alertFirstButtonReturn && field.stringValue == replacement,
            "⌘V 替换选区，确认后读取安全输入")
    }

    private func exerciseRecovery() async throws {
        ledger.providerFactory = { MockProvider($0, $1) }
        ledger.configure(.standard, boarding, prefs.plan)
        ledger.configure(.offline, nil, prefs.plan)
        startMeter()
        try await pause(0.1)
        try check(
            ride?.origin != nil && ride?.origin?.total == nil && scene.head.dial?.price == "—", "断网开表只计时")
        ledger.configure(.standard, golden, prefs.plan)
        finishMeter()
        try await pause(0.25)
        try check(lastTrip?.total == nil, "后到的终点数据不填补缺失起点")
        hide()
        var interrupted = Ride(Scope(), boarding, Set(Field.allCases))
        interrupted.origin = try MockProvider().sample(interrupted.scope, interrupted.from, boarding)
        interrupted.end = golden
        interrupted.name = "恢复演示"
        let saved = MeterRecovery(
            version: 1, ride: interrupted, clock: MockClock(golden.addingTimeInterval(600)), threshold: nil,
            scenario: .standard)
        let data = try JSONEncoder().encode(saved)
        restoreRide(try JSONDecoder().decode(MeterRecovery.self, from: data))
        try await pause(0.25)
        try check(lastTrip?.end == golden && lastTrip?.total == 3.27 && !visible, "恢复结单沿用原截止时刻")
        let endOfMonth = calendar().dateInterval(of: .month, for: golden)!.end
        change(.midnight, endOfMonth.addingTimeInterval(-10))
        try await pause(0.25)
        startMeter()
        try await pause(0.1)
        advanceClock()
        try await pause(0.2)
        finishMeter()
        try await pause(0.35)
        try check(
            latest?.day == latest?.month && lastTrip?.total != nil
                && lastTrip?.end == endOfMonth.addingTimeInterval(10), "跨年快进 20 秒，按同一起日结算")
        hide()
    }
}

/// Deterministic short ride with detailed readings deliberately arriving out of order.
private struct SlowDetails: UsageProvider {
    let id = "mock"
    let capabilities = Set(Field.allCases)

    func snapshot(_ query: Query) async throws -> UsageSnapshot { try MockProvider().read(query) }

    func counters(scope: Scope, from: Date, through: Date, fields: Set<Field>) async throws -> CounterSample {
        let atStart = through == boarding
        let amount: Decimal = atStart ? 50 : 53
        let details = fields.contains(.tools)
        if details && atStart { try await pause(0.6) }
        return CounterSample(
            scope: scope, from: from, at: through, total: amount,
            tools: details ? [Tool("Ink Fox", amount, nil)] : nil, tokens: atStart ? 0 : 50)
    }
}
