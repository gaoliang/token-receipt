import AppKit
import QuartzCore
import ReceiptCore
import Thermal

/// A single display clock drives the feed, grip, drawer and free-flight phases.
extension Scene {
    func stopSound() {
        motor?.stop()
        rip?.stop()
    }

    func play(_ sound: Sound) {
        stopSound()
        guard owner.prefs.sound && !owner.testing else { return }
        (sound == .feed ? motor : rip)?.play()
    }

    func startClock() {
        guard !tickActive else { return }
        if #available(macOS 14, *), renderer.metal != nil {
            let l = displayLink(target: self, selector: #selector(frameTick(_:)))
            let rate = Float(max(60, window?.screen?.maximumFramesPerSecond ?? 60))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: rate, preferred: rate)
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(
                timeInterval: 1 / 60, target: self, selector: #selector(timerTick), userInfo: nil,
                repeats: true)
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
    @available(macOS 14, *) @objc func frameTick(_ l: CADisplayLink) { tick(l.targetTimestamp) }

    @objc func timerTick() { tick(CACurrentMediaTime()) }

    func stopClock() {
        if #available(macOS 14, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
        timer?.invalidate()
        timer = nil
    }

    func flip(_ active: Bool) {
        let target = active ? 1.0 : 0
        if (flipMotion?.to ?? head.flip) == target { return }
        if reduced || !owner.visible {
            head.flip = target
            flipMotion = nil
        } else {
            flipMotion = Motion(start: CACurrentMediaTime(), from: head.flip, to: target)
            startClock()
        }
        redrawHead()
    }

    func drawer(_ open: Bool) {
        if !open { commit() }
        let target = open ? 158.0 : 0
        guard (drawerMotion?.to ?? head.drawer) != target else { return }
        clearTips()
        if reduced || !owner.visible {
            drawerMotion = nil
            head.drawer = target
            reposition()
            tips()
            owner.resize()
            owner.drawerDone()
        } else {
            drawerMotion = Motion(start: CACurrentMediaTime(), from: head.drawer, to: target)
            owner.resize()
            startClock()
        }
    }

    func drawDots() {
        guard case .loading = paper?.body, state == .resting else { return }
        atomicFrame {
            loadingDots.frame = boxRect(245, head.slot + 111, 24, 8)
            loadingDots.sublayers = nil
            for i in 0..<dots {
                let dot = CALayer()
                dot.frame = boxRect(Double(7 * i), 0, 3.5, 3.5)
                dot.cornerRadius = 1.75
                dot.backgroundColor = color(ink, 0.85).cgColor
                loadingDots.addSublayer(dot)
            }
            if loadingDots.superlayer == nil { layer?.addSublayer(loadingDots) }
        }
    }

    func reposition() {
        if flight == nil { renderer.anchor(head.slot) }
        atomicFrame {
            loadingDots.frame.origin.y = head.slot + 111
            notice.frame.origin.y = head.slot + 9
        }
        name.frame = boxRect(71, 66, 248, 22)
        redrawHead()
    }

    func redrawHead() { setNeedsDisplay(boxRect(0, 0, 390, 258)) }

    func tick(_ now: Double) {
        if let m = flipMotion {
            head.flip = m.from + (m.to - m.from) * turn(now - m.start)
            if now - m.start >= 0.32 {
                head.flip = m.to
                flipMotion = nil
            }
            redrawHead()
        }
        if let m = drawerMotion {
            let t = max(0, min(1, (now - m.start) / 0.24))
            head.drawer = m.from + (m.to - m.from) * (1 - pow(1 - t, 3))
            reposition()
            if t >= 1 {
                drawerMotion = nil
                head.drawer = m.to
                owner.resize()
                tips()
                owner.drawerDone()
            }
        }
        if let t = blinkStart {
            head.flash = 0.97 * max(0, 1 - (now - t) / 0.36)
            if head.flash == 0 { blinkStart = nil }
            redrawHead()
        }
        let t = max(0, now - start)
        switch state {
        case .feeding:
            let short = paper?.body.printable == false
            if t >= (short ? 0.28 : 1.5) {
                settle()
            } else {
                var p = rest
                p.time = t
                renderer.draw(p, short ? 1 - pow(1 - t / 0.28, 3) : advance(t))
                let dim = t < 1 ? Int(t * 13) % 2 == 1 : owner.fetching
                if head.dim != dim {
                    head.dim = dim
                    redrawHead()
                }
            }
        case .bouncing:
            if t >= 0.38 { settle() } else if let grip { renderer.draw(grip.bounce(t)) }
        case .flying:
            if t >= 0.94 {
                completeTear()
            } else if var pose = grip?.pose {
                pose.tear = t / 0.94
                renderer.draw(pose)
                flight?.move(pose)
            }
        default: break
        }
        if flipMotion == nil && drawerMotion == nil && blinkStart == nil
            && ![.feeding, .bouncing, .flying].contains(state)
        {
            stopClock()
        }
    }

    func settle(applyPending: Bool = true) {
        state = .resting
        grip = nil
        renderer.draw(rest)
        head.dim = false
        redrawHead()
        tips()
        if applyPending { owner.settled() }
    }

    func load(_ p: Paper?, feed: Bool = true) {
        cleanupFlight()
        clearTips()
        stopSound()
        clearMessage()
        grip = nil
        paperTap = nil
        afterTear = ""
        dotTimer?.invalidate()
        dotTimer = nil
        loadingDots.removeFromSuperlayer()
        dots = 0
        renderer.load(p, Double(window?.backingScaleFactor ?? 2))
        owner.exporter.prepare(p)
        state = p == nil ? .empty : .resting
        owner.resize()
        reposition()
        head.main = p?.body.taxi == true ? .back : .reprint
        head.led = 0xffba3d
        head.dim = false
        if let p {
            switch p.body {
            case .welcome: head.main = .connect
            case .overview(let overview) where !overview.hasReadings:
                if overview.waitingForFirstReading {
                    head.main = .loading
                } else if overview.retryTarget != nil {
                    head.main = .retry
                } else if overview.waitingForUsage {
                    head.main = .refresh
                } else {
                    head.main = .settings
                }
            case .error:
                head.main = .retry
                head.led = 0xff5334
            case .loading:
                head.main = .loading
                dotTimer = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.dots = self.dots % 3 + 1
                        self.head.dim.toggle()
                        self.drawDots()
                        self.redrawHead()
                    }
                }
            case .taxi: head.led = 0x42f8ad
            default: break
            }
            if feed && !reduced && owner.visible {
                state = .feeding
                start = CACurrentMediaTime()
                tick(start)
                startClock()
                if p.body.printable { play(.feed) }
            } else {
                renderer.draw(rest)
            }
            if feed && p.body.printable && !owner.testing && !owner.prefs.taught {
                DispatchQueue.main.asyncAfter(deadline: .now() + (reduced ? 0.1 : 1.63)) { [weak self] in
                    guard let self, self.owner.visible, self.state == .resting,
                        self.paper?.version == p.version
                    else { return }
                    self.owner.prefs.taught = true
                    self.showTearGuide()
                }
            }
        }
        tips()
        needsDisplay = true
    }

    func close() {
        commit()
        stopClock()
        stopSound()
        clearTips()
        clearMessage()
        dotTimer?.invalidate()
        dotTimer = nil
        flipMotion = nil
        drawerMotion = nil
        blinkStart = nil
        head.flash = 0
        head.drawer = 0
        head.flip = owner.running ? 1 : 0
        head.dim = false
        head.pressed = nil
        action = nil
        paperTap = nil
        if state == .flying {
            cleanupFlight()
            renderer.load(nil)
            owner.exporter.prepare(nil)
            state = .torn
        } else if state != .exporting && paper != nil {
            state = .resting
            renderer.draw(rest)
        }
        grip = nil
    }

    func cleanupFlight() {
        if let flight {
            atomicFrame {
                flight.stop()
                layer?.addSublayer(renderer.host)
                renderer.anchor(head.slot)
            }
            self.flight = nil
        }
    }

    func completeTear() {
        let taxi = paper?.body.taxi == true
        cleanupFlight()
        renderer.load(nil)
        owner.exporter.prepare(nil)
        state = .torn
        grip = nil
        clearTips()
        owner.torn(taxi)
        tips()
        if !afterTear.isEmpty {
            toast(afterTear, true)
            afterTear = ""
        }
    }

    func bounce() {
        if reduced || !owner.visible {
            settle()
            return
        }
        start = CACurrentMediaTime()
        state = .bouncing
        startClock()
    }

    func exportReceipt(_ dest: Destination, _ tear: Bool = false, explicit: Bool = false) {
        guard let p = paper, p.body.printable, !owner.exporter.busy,
            tear || state == .resting || state == .feeding
        else { return }
        if tear { state = .exporting }
        owner.exporter.exportReceipt(p, dest, tear: tear) { [weak self] result in
            guard let self else { return }
            guard self.paper?.version == p.version else { return }
            if !result.success {
                if tear { self.bounce() } else { self.owner.settled() }
                self.toast(result.error, true)
                return
            }
            if result.copied && self.owner.visible {
                self.blinkStart = CACurrentMediaTime()
                self.startClock()
            }
            if !tear {
                self.owner.settled()
                if explicit {
                    self.toast(
                        result.copied
                            ? L10n.text("已复制图片", "Image copied")
                            : L10n.text("已保存至下载文件夹", "Saved to Downloads"))
                }
                return
            }
            self.afterTear = result.error
            self.clearMessage()
            self.clearTips()
            if !self.owner.testing && self.owner.thermalPrinter.printOnTear
                && !self.owner.thermalPrinter.isBusy && self.owner.thermalPrinter.hasSavedPrinter
            {
                self.owner.thermalPrinter.printBitmap(p.thermalBitmap())
            }
            if self.owner.visible { self.play(.tear) }
            guard !self.reduced, self.owner.visible, self.grip != nil, let screen = self.window?.screen else {
                self.completeTear()
                return
            }
            let url = self.owner.exporter.folder
            self.flight = FlyingSheet(
                self, self.owner.panel, self.renderer, self.head.slot, p.height, result,
                self.owner.landing.target(screen, url), url)
            self.state = .flying
            self.start = CACurrentMediaTime()
            self.tick(self.start)
            self.startClock()
        }
    }
}
