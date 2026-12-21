import AppKit
import Metal
import QuartzCore
import ReceiptCore
import Thermal

func atomicFrame(_ paint: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    paint()
    CATransaction.commit()
}
private let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct V {float x,y,z,u,v,light;};

    struct O {float4 position [[position]];float2 uv;float light;};
    vertex O transform(uint i [[vertex_id]],const device V *vertices [[buffer(0)]],constant float2 &size [[buffer(1)]]){
        V p=vertices[i];
        return {float4(2*p.x/size.x-1,1-2*p.y/size.y,0,1),float2(p.u+.5,p.v+.5),p.light};
    }
    fragment float4 shade(O p [[stage_in]],texture2d<float> stock [[texture(0)]],bool front [[front_facing]]){
        constexpr sampler s(coord::pixel, address::clamp_to_edge, filter::linear);
        float4 t=stock.sample(s,p.uv);
        if (t.a<.00784) discard_fragment();
        if(!front) t.rgb=t.rgb*.2+.72*t.a;
        return float4(min(t.rgb*p.light,t.a),t.a);
    }
    """

final class GPU {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let indices: MTLBuffer
    let slots: [(MTLBuffer, DispatchSemaphore)]
    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            let lib = try? device.makeLibrary(source: shader, options: nil),
            let ib = device.makeBuffer(length: Int(indexCount) * 2, options: .storageModeShared)
        else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "transform")
        d.fragmentFunction = lib.makeFunction(name: "shade")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        triangles(ib.contents().assumingMemoryBound(to: UInt16.self))
        indices = ib
        self.device = device
        self.pipeline = pipeline
        self.queue = queue
        slots = (0..<3).compactMap { _ in
            device.makeBuffer(
                length: Int(vertexCount) * MemoryLayout<Vertex>.stride, options: .storageModeShared
            ).map { ($0, DispatchSemaphore(value: 1)) }
        }
        if slots.count != 3 { return nil }
    }
}

final class Renderer {
    private enum Submission { case submitted, busy, failed }

    let host = CALayer()
    let gpu: GPU?
    var metal: CAMetalLayer?
    var texture: MTLTexture?
    var paper: Paper?
    var measure = false
    var intervals = [String: [Double]]()
    private var frame = 0
    private var still: CGImage?
    private var cpu: Bitmap?
    private lazy var cpuVertices = [Vertex](repeating: Vertex(), count: Int(vertexCount))

    init(cpu: Bool) {
        gpu = cpu ? nil : GPU()
        host.shadowColor = color(0x110c05).cgColor
        host.shadowOpacity = 0.29
        host.shadowOffset = CGSize(width: 0, height: 7)
    }

    func load(_ p: Paper?, _ scale: Double = 2) {
        atomicFrame {
            paper = p
            texture = nil
            metal?.removeFromSuperlayer()
            metal = nil
            still = nil
            cpu = nil
            host.contents = nil
            host.isHidden = p == nil
            guard let p else { return }
            host.bounds = boxRect(0, 0, 470, p.height + 112)
            guard let gpu, p.master.height <= 16384 else { return }
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: p.master.width, height: p.master.height, mipmapped: false)
            desc.usage = .shaderRead
            guard let tex = gpu.device.makeTexture(descriptor: desc) else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, p.master.width, p.master.height), mipmapLevel: 0,
                withBytes: p.stock.bytes, bytesPerRow: p.master.bytesPerRow)
            texture = tex
            let layer = CAMetalLayer()
            layer.device = gpu.device
            layer.pixelFormat = .bgra8Unorm
            layer.colorspace = rgb
            layer.isOpaque = false
            layer.framebufferOnly = true
            layer.frame = host.bounds
            host.addSublayer(layer)
            metal = layer
            updateScale(scale)
        }
    }

    func updateScale(_ scale: Double) {
        guard let metal else { return }
        atomicFrame {
            metal.contentsScale = scale
            metal.drawableSize = CGSize(
                width: round(host.bounds.width * scale),
                height: round(host.bounds.height * scale))
        }
    }

    func anchor(_ y: Double) {
        atomicFrame {
            host.anchorPoint = pt(0.5, 0)
            host.position = pt(195, y)
            host.opacity = 1
            host.setAffineTransform(.identity)
        }
    }

    func draw(_ pose: Pose, _ progress: Double = 1) {
        guard let p = paper else { return }
        let frozen = pose.time >= 1.5 && pose.pull == 0 && pose.dragX == 0 && pose.tear == 0 && progress == 1
        atomicFrame {
            host.shadowRadius = 8 + 0.09 * pose.pull
            if let layer = metal, let gpu, let tex = texture {
                switch render(gpu, layer, tex, p, pose, progress) {
                case .submitted:
                    if layer.isHidden {
                        layer.isHidden = false
                        host.contents = nil
                    }
                    return
                case .busy:
                    // Animation frames may be skipped. A final or reduced-motion
                    // frame has no next tick, so finish it on the CPU instead.
                    guard frozen else { return }
                    layer.isHidden = true
                case .failed:
                    layer.removeFromSuperlayer()
                    metal = nil
                    texture = nil
                }
            }
            if frozen, let still {
                host.contents = still
                return
            }
            let scale = p.master.height > 16384 ? 1.0 : 2.0
            if cpu == nil { cpu = Bitmap(470, p.height + 112, scale) }
            guard let b = cpu else { return }
            let w = Int32(b.c.width)
            let h = Int32(b.c.height)
            let n = mesh(&cpuVertices, pose, p.height, progress, scale, w, 0)
            raster(
                b.bytes, w, h, cpuVertices, n, p.stock.bytes, Int32(p.master.width), Int32(p.master.height))
            let img = b.image
            host.contents = img
            if measure && (pose.tear > 0 || pose.time < 1.5) {
                // CPU layers do not report a drawable presentation timestamp.
                intervals[pose.tear > 0 ? "tear" : "feed", default: []].append(CACurrentMediaTime())
            }
            if frozen { still = img }
        }
    }

    private func render(
        _ gpu: GPU, _ layer: CAMetalLayer, _ texture: MTLTexture, _ paper: Paper, _ pose: Pose,
        _ progress: Double
    ) -> Submission {
        let (buffer, lock) = gpu.slots[frame % gpu.slots.count]
        guard lock.wait(timeout: .now()) == .success else { return .busy }
        frame += 1
        let w = Int32(layer.drawableSize.width)
        let rows = mesh(
            buffer.contents().assumingMemoryBound(to: Vertex.self), pose, paper.height, progress,
            Double(w) / 470, w, 0)
        guard let d = layer.nextDrawable(), let cb = gpu.queue.makeCommandBuffer() else {
            lock.signal()
            return .failed
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = d.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let e = cb.makeRenderCommandEncoder(descriptor: pass) else {
            lock.signal()
            return .failed
        }
        var size = SIMD2<Float>(Float(w), Float(d.texture.height))
        e.setRenderPipelineState(gpu.pipeline)
        e.setFrontFacing(.clockwise)
        e.setCullMode(.none)
        e.setVertexBuffer(buffer, offset: 0, index: 0)
        e.setVertexBytes(&size, length: 8, index: 1)
        e.setFragmentTexture(texture, index: 0)
        if rows > 0 {
            e.drawIndexedPrimitives(
                type: .triangle, indexCount: Int(rows) * Int(columns) * 6, indexType: .uint16,
                indexBuffer: gpu.indices,
                indexBufferOffset: 0)
        }
        e.endEncoding()
        if measure && (pose.tear > 0 || pose.time < 1.5) {
            let key = pose.tear > 0 ? "tear" : "feed"
            d.addPresentedHandler { [weak self] drawable in
                let time = drawable.presentedTime
                if time > 0 { DispatchQueue.main.async { self?.intervals[key, default: []].append(time) } }
            }
        }
        cb.addCompletedHandler { _ in lock.signal() }
        cb.present(d)
        cb.commit()
        return .submitted
    }
}
