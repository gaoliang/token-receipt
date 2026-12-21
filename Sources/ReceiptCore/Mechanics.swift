import Foundation
import Thermal

package enum Sound: CaseIterable {
    case feed, tear

    package func wav() -> Data {
        var seed: UInt32 = 0xb01750
        var fast = 0.0
        var slow = 0.0
        func noise() -> Double {
            seed = 1_664_525 &* seed &+ 1_013_904_223
            let white = 2 * Double(seed) / 4_294_967_295 - 1
            fast += 0.63 * (white - fast)
            slow += 0.14 * (white - slow)
            return fast - slow
        }
        var samples = [Double](repeating: 0, count: self == .feed ? 27360 : 6000)
        let tau = Double.pi * 2
        let fs = 24000.0
        func hit(_ ms: Int, _ pitch: Double, _ gain: Double) {
            for j in 0..<1200 {
                let t = Double(j) / fs
                let phase = tau * pitch * t
                let body = sin(phase) + 0.45 * sin(2.73 * phase)
                let snap = 2.2 * noise() * exp(-220 * t)
                samples[ms * 24 + j] += gain * min(1, 1400 * t) * (snap + body * exp(-105 * t))
            }
        }
        if self == .feed {
            hit(1, 465, 0.36)
            hit(23, 710, 0.19)
            for (start, duration) in [(40, 275), (345, 330), (710, 290)] {
                var phase = 0.0
                for j in 0..<duration * 24 {
                    let t = Double(j) / fs
                    let ramp = min(1, t / 0.016, (Double(duration) / 1000 - t) / 0.020)
                    let hz = 142 + 58 * ramp + 4 * sin(tau * 9 * t)
                    phase += tau * hz / fs
                    let steps = 0.16 * sin(phase) + 0.11 * sin(3 * phase) + 0.05 * sin(7 * phase)
                    let friction = noise() * (0.30 + 0.19 * sin(phase / 2))
                    samples[start * 24 + j] += ramp * (steps + friction)
                }
            }
            hit(1000, 370, 0.52)
            hit(1041, 680, 0.31)
            hit(1087, 320, 0.17)
        } else {
            var fibers = 0.0
            for i in samples.indices {
                let t = Double(i) / fs
                let envelope = min(1, t / 0.018, (0.25 - t) / 0.085)
                let phase = tau * (60 * t + 210 * t * t)
                if sin(phase) > 0.94 { fibers = 0.85 + 0.65 * noise() }
                fibers *= 0.982
                samples[i] = envelope * (0.25 + fibers) * noise()
            }
        }
        let peak = max(0.001, samples.map(abs).max()!)
        var data = Data("RIFF".utf8)
        func add<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { data.append(contentsOf: $0) }
        }
        add(UInt32(36 + samples.count * 2))
        data += Data("WAVEfmt ".utf8)
        add(UInt32(16))
        add(UInt16(1))
        add(UInt16(1))
        add(UInt32(24000))
        add(UInt32(48000))
        add(UInt16(2))
        add(UInt16(16))
        data += Data("data".utf8)
        add(UInt32(samples.count * 2))
        for x in samples { add(Int16(28000 * x / peak)) }
        return data
    }
}

package struct Grip {
    package let origin: CGPoint
    package var last: CGPoint
    package var time: Double
    package var didDrag = false
    package var pose = Pose()

    package init(_ start: CGPoint, _ stamp: Double, _ slot: Double, _ h: Double) {
        origin = start
        last = start
        time = stamp
        pose.time = 1.5
        pose.gripX = max(-1, min(1, (start.x - 195) / 151))
        pose.gripY = max(0, min(1, (start.y - slot) / h))
    }

    package mutating func update(_ p: CGPoint, _ now: Double, release: Bool = false) {
        let x = p.x - origin.x
        let y = p.y - origin.y
        if hypot(x, y) > 3 { didDrag = true }
        if p.x != last.x || p.y != last.y {
            let v = (p.x - last.x) / max(0.004, now - time)
            pose.flick = 0.5 * (pose.flick + tanh(v / 520))
            time = now
            last = p
        }
        pose.dragX = 44 * tanh(x / 48)
        pose.pull = max(0, min(70, y))
        if release { pose.flick *= exp(-12 * max(0, now - time)) }
    }
    package var shouldTear: Bool { pose.pull > 30 }

    package func bounce(_ t: Double) -> Pose {
        let q = min(1, max(0, t / 0.38))
        let decay = exp(-4.2 * q) * (1 - q)
        var p = pose
        p.flick = 0
        p.pull *= decay
        p.dragX *= decay * (cos(10 * q) + 0.43 * sin(10 * q))
        return p
    }
}

package func turn(_ t: Double) -> Double {
    let u = min(1, max(0, t / 0.32))
    return u < 0.8 ? (1 - cos(.pi * u / 0.8)) / 2 : 1 - 0.042 * sin(5 * Double.pi * (u - 0.8))
}

package struct Flight {
    package var center: CGPoint
    package var scale: Double
    package var angle: Double
    package var alpha: Double
    package var q: Double

    package init(_ p: Pose, _ start: CGPoint, _ end: CGPoint, _ zoom: Double, _ saved: Bool) {
        q = min(1, max(0, (p.tear - 0.305) / 0.61))
        let arc = sin(.pi * q)
        let side = p.gripX + 0.008 * p.dragX < 0 ? -1.0 : 1.0
        let lateral = (0.45 * p.dragX + 16 * side + 18 * p.flick) * arc
        angle = (0.18 * side + 0.08 * p.flick) * sin(1.45 * .pi * q)
        let travel = saved ? q * q * (2.6 - 1.6 * q) : q * q
        let x = lateral + (saved ? 42 * side * arc : 0)
        let y = saved ? 42 * arc - 18 * sin(2 * .pi * q) : 0
        center = CGPoint(
            x: start.x + (end.x - start.x) * travel + x * zoom,
            y: start.y + (end.y - start.y) * travel + y * zoom)
        scale = saved ? zoom * max(0.012, 1 - q * q * (2.9 - 1.9 * q)) : zoom
        alpha = min(1, 15 * (1 - q))
    }
}
