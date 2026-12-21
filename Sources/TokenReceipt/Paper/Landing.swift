import AppKit
import ReceiptCore
import Thermal

struct DockPosition: Codable {
    var screen: UInt32
    var w: Double
    var h: Double
    var edge: Int
    var x: Double
    var y: Double
}

struct Geometry: Equatable {
    let id: UInt32
    let full: CGRect
    let area: CGRect
    var edge: Int {
        let spaces = [area.minY - full.minY, area.minX - full.minX, full.maxX - area.maxX]
        return spaces.firstIndex(of: spaces.max()!)!
    }
    var thickness: Double { [area.minY - full.minY, area.minX - full.minX, full.maxX - area.maxX][edge] }
    var fallback: CGPoint {
        pt(edge == 1 ? area.minX + 34 : area.maxX - (edge == 0 ? 64 : 34), area.minY + (edge == 0 ? 34 : 64))
    }

    init(_ screen: NSScreen) {
        id =
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            ?? 0
        full = screen.frame
        area = screen.visibleFrame
    }

    func capture(_ p: CGPoint) -> DockPosition? {
        let x = p.x - full.minX
        let y = p.y - full.minY
        guard full.contains(p), [y, x, full.width - x][edge] <= max(115, 1.8 * thickness) else { return nil }
        return DockPosition(screen: id, w: full.width, h: full.height, edge: edge, x: x, y: y)
    }

    func resolve(_ p: DockPosition) -> CGPoint? {
        guard p.screen == id, p.w == full.width, p.h == full.height, p.edge == edge else { return nil }
        return pt(full.minX + p.x, full.minY + p.y)
    }

    func estimate(_ downloads: URL) -> CGPoint? {
        guard thickness > 8, let prefs = UserDefaults.standard.persistentDomain(forName: "com.apple.dock"),
            let stacks = prefs["persistent-others"] as? [[String: Any]],
            let apps = prefs["persistent-apps"] as? [Any],
            let index = stacks.firstIndex(where: { item in
                guard let tile = item["tile-data"] as? [String: Any],
                    let data = tile["file-data"] as? [String: Any],
                    let path = data["_CFURLString"] as? String, let url = URL(string: path)
                else { return false }
                return url.standardizedFileURL.path == downloads.standardizedFileURL.path
            })
        else { return nil }
        let recent = (prefs["recent-apps"] as? [Any])?.count ?? 0
        let n = Double(apps.count + recent + stacks.count + 2) + 0.38 * (recent > 0 ? 2 : 1)
        let span = Double(edge == 0 ? full.width : area.height)
        let e = min(11, 0.17 * thickness)
        let pitch = min(max(10, 1.13 * (prefs["tilesize"] as? Double ?? 48)), (span - 2 * e) / n)
        let distance = max(e, (span - n * pitch) / 2) + (Double(stacks.count - index) + 0.5) * pitch
        return edge == 0
            ? pt(full.maxX - distance, full.minY + thickness / 2)
            : pt(edge == 1 ? full.minX + thickness / 2 : full.maxX - thickness / 2, area.minY + distance)
    }
}

@MainActor final class Landing {
    var cached: (CGPoint, [Geometry], Double)?
    var manual: DockPosition?
    var isolated = false

    func prefetch(_ folder: URL) {
        guard !isolated, AXIsProcessTrusted(),
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?
                .processIdentifier
        else { return }
        let screens = NSScreen.screens.map(Geometry.init)
        let folderName = FileManager.default.displayName(atPath: folder.path)
        DispatchQueue.global(qos: .userInitiated).async {
            let start = CACurrentMediaTime()
            func value(_ item: AXUIElement, _ attr: String) -> AnyObject? {
                guard CACurrentMediaTime() - start < 0.15 else { return nil }
                AXUIElementSetMessagingTimeout(item, 0.035)
                var obj: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, attr as CFString, &obj) == .success else {
                    return nil
                }
                return obj
            }
            let dock = AXUIElementCreateApplication(pid)
            guard let list = (value(dock, kAXChildrenAttribute) as? [AXUIElement])?.first,
                let items = value(list, kAXChildrenAttribute) as? [AXUIElement], let primary = screens.first
            else { return }
            for item in items.reversed() {
                guard let role = value(item, kAXSubroleAttribute) as? String, role == "AXFolderDockItem"
                else { continue }
                if let url = value(item, kAXURLAttribute) as? URL {
                    guard url.standardizedFileURL.path == folder.standardizedFileURL.path else { continue }
                } else if value(item, kAXTitleAttribute) as? String != folderName {
                    continue
                }
                guard let pos = value(item, kAXPositionAttribute), let size = value(item, kAXSizeAttribute),
                    CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
                else { continue }
                var point = CGPoint.zero
                var sz = CGSize.zero
                var hit: AXUIElement?
                guard AXValueGetValue(pos as! AXValue, .cgPoint, &point),
                    AXValueGetValue(size as! AXValue, .cgSize, &sz), sz.width > 1, sz.height > 1
                else { continue }
                point.x += sz.width / 2
                point.y += sz.height / 2
                guard CACurrentMediaTime() - start < 0.15,
                    AXUIElementCopyElementAtPosition(dock, Float(point.x), Float(point.y), &hit) == .success,
                    let hit, CFEqual(hit, item)
                else { continue }
                let result = pt(primary.full.minX + point.x, primary.full.maxY - point.y)
                DispatchQueue.main.async { self.cached = (result, screens, start) }
                return
            }
        }
    }

    func target(_ source: NSScreen, _ folder: URL) -> (CGPoint, Bool) {
        let screens = NSScreen.screens.map(Geometry.init)
        let origin = Geometry(source)
        if let (p, all, t) = cached, all == screens, CACurrentMediaTime() - t < 3 { return (p, false) }
        if let manual, let p = screens.compactMap({ $0.resolve(manual) }).first { return (p, false) }
        if !isolated, let estimate = ([origin] + screens).compactMap({ $0.estimate(folder) }).first {
            return (estimate, false)
        }
        return (origin.fallback, true)
    }
}

@MainActor final class FlyingSheet {
    let window: NSPanel
    let source: CGPoint
    let end: CGPoint
    let zoom: Double
    let saved: Bool
    let folder = CALayer()
    let host: CALayer

    init(
        _ view: NSView, _ parent: NSPanel, _ renderer: Renderer, _ slot: Double, _ height: Double,
        _ result: ResultSlip, _ target: (CGPoint, Bool), _ downloads: URL
    ) {
        host = renderer.host
        saved = result.file != nil
        let frame = parent.convertToScreen(view.convert(boxRect(-40, slot, 470, height + 112), to: nil))
        let screen = parent.screen ?? NSScreen.screens[0]
        zoom = frame.width / 470
        let destination = saved ? target.0 : pt(frame.midX, screen.frame.minY - frame.height / 2)
        let bounds = frame.union(boxRect(destination.x, destination.y, 1, 1)).insetBy(dx: -110, dy: -78)
            .intersection(NSScreen.screens.map(\.frame).reduce(.null) { $0.union($1) })
        window = NSPanel(
            contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        source = pt(frame.midX - bounds.minX, frame.maxY - height * zoom / 2 - bounds.minY)
        end = pt(destination.x - bounds.minX, destination.y - bounds.minY)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.level = parent.level
        window.animationBehavior = .none
        let content = NSView(frame: boxRect(0, 0, bounds.width, bounds.height))
        content.wantsLayer = true
        window.contentView = content
        atomicFrame {
            if saved && target.1 {
                folder.bounds = boxRect(0, 0, 54, 54)
                folder.position = end
                folder.opacity = 0
                folder.contents = NSWorkspace.shared.icon(forFile: downloads.path)
                content.layer!.addSublayer(folder)
            }
            host.removeFromSuperlayer()
            content.layer!.addSublayer(host)
            host.anchorPoint = pt(0.5, 1 - height / (2 * (height + 112)))
            host.position = source
            host.setAffineTransform(CGAffineTransform(scaleX: zoom, y: zoom))
        }
        parent.addChildWindow(window, ordered: .above)
        window.orderFrontRegardless()
    }

    func move(_ p: Pose) {
        let f = Flight(p, source, end, zoom, saved)
        atomicFrame {
            host.position = f.center
            host.setAffineTransform(
                CGAffineTransform(rotationAngle: -f.angle).scaledBy(x: f.scale, y: f.scale))
            host.opacity = Float(f.alpha)
            let a = min(1, max(0, (f.q - 0.42) / 0.21))
            let scale = 0.74 + 0.26 * a + 0.15 * max(0, 1 - 14 * abs(p.tear - 0.914))
            folder.opacity = Float(a * min(1, 14 * (1 - p.tear)))
            folder.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        }
    }

    func stop() {
        host.removeFromSuperlayer()
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
    }
}
