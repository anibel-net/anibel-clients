import Metal

enum UpscaleMode: String, CaseIterable {
    case off, anime4k, detail, sharp, four = "4x"

    var label: String {
        switch self {
        case .off: "Выключана"
        case .anime4k: "Anime4K 2×"
        case .detail: "2× · Дэталі"
        case .sharp: "2× · Рэзкасць"
        case .four: "Anime4K 4×"
        }
    }
}

/// Rust selects the model, texture reuse and work order. Frames stay in Metal.
@MainActor
final class Anime4K {
    enum Failure: Error { case unavailable, frame }

    private struct Surface: Decodable {
        let scale: Int
        let color: Bool
    }

    private struct Stage {
        let pipeline: MTLComputePipelineState
        let inputs: [Int]
        let target: Int
    }

    static func load(core: CoreClient, mode: UpscaleMode) async throws -> Anime4K {
        struct Plan: Decodable {
            struct Pass: Decodable {
                let shader: String
                let inputs: [Int]
                let target: Int
            }
            let passes: [Pass]
            let surfaces: [Surface]
            let scale, maxWidth, maxHeight: Int
        }
        let plan: Plan = try await core.call(.videoUpscale, ["renderer": .string("metal"), "mode": .string(mode.rawValue)])
        guard [2, 4].contains(plan.scale), (1...1920).contains(plan.maxWidth), (1...1080).contains(plan.maxHeight),
              plan.surfaces.allSatisfy({ (1...plan.scale).contains($0.scale) }),
              plan.passes.last?.target == 0, let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { throw Failure.unavailable }
        let library = try await device.makeLibrary(source: plan.passes.map(\.shader).joined(separator: "\n"), options: nil)
        var stages: [Stage] = []
        for (index, pass) in plan.passes.enumerated() {
            try Task.checkCancellation()
            guard (pass.inputs + [pass.target]).allSatisfy({ (0...plan.surfaces.count).contains($0) }),
                  let function = library.makeFunction(name: "anime4k_\(index)") else { throw Failure.unavailable }
            let pipeline = try await device.makeComputePipelineState(function: function)
            stages.append(Stage(pipeline: pipeline, inputs: pass.inputs, target: pass.target))
        }
        return Anime4K(mode, queue, stages, plan.surfaces, plan.scale, plan.maxWidth, plan.maxHeight)
    }

    let mode: UpscaleMode
    let scale: Int
    var device: MTLDevice { queue.device }
    private let queue: MTLCommandQueue
    private let stages: [Stage]
    private let surfaces: [Surface]
    private let maxWidth, maxHeight: Int
    private var scratch: [MTLTexture] = []

    private init(_ mode: UpscaleMode, _ queue: MTLCommandQueue, _ stages: [Stage], _ surfaces: [Surface],
                 _ scale: Int, _ maxWidth: Int, _ maxHeight: Int) {
        self.mode = mode
        self.queue = queue
        self.stages = stages
        self.surfaces = surfaces
        self.scale = scale
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
    }

    func accepts(width: Int, height: Int) -> Bool {
        (1...maxWidth).contains(width) && (1...maxHeight).contains(height)
    }

    // One ordered queue can reuse all intermediates across frames.
    func encode(source: MTLTexture, target: MTLTexture) throws -> MTLCommandBuffer {
        let width = source.width, height = source.height
        guard accepts(width: width, height: height), target.width == width * scale, target.height == height * scale,
              let buffer = queue.makeCommandBuffer() else { throw Failure.frame }
        if scratch.first?.width != width || scratch.first?.height != height {
            scratch.removeAll()
            scratch = try surfaces.map { surface in
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: surface.color ? .rgba8Unorm : .rgba16Float,
                    width: width * surface.scale, height: height * surface.scale, mipmapped: false)
                descriptor.usage = [.shaderRead, .shaderWrite]
                descriptor.storageMode = .private
                guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure.frame }
                return texture
            }
        }
        for stage in stages {
            guard let encoder = buffer.makeComputeCommandEncoder() else { throw Failure.frame }
            let output = stage.target == 0 ? target : scratch[stage.target - 1]
            encoder.setComputePipelineState(stage.pipeline)
            for (index, input) in stage.inputs.enumerated() {
                encoder.setTexture(input == 0 ? source : scratch[input - 1], index: index)
            }
            encoder.setTexture(output, index: stage.inputs.count)
            let w = stage.pipeline.threadExecutionWidth
            let h = min(8, stage.pipeline.maxTotalThreadsPerThreadgroup / w)
            encoder.dispatchThreadgroups(MTLSize(width: (output.width + w - 1) / w, height: (output.height + h - 1) / h, depth: 1),
                                         threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
            encoder.endEncoding()
        }
        return buffer
    }
}
