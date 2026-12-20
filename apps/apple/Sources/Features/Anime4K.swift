import Metal

/// The core supplies the model and shader programs. All video data stays in Metal.
@MainActor
final class Anime4K {
    enum Failure: Error { case unavailable, frame }

    static func load(core: CoreClient) async throws -> Anime4K {
        struct Plan: Decodable {
            let passes: [String]
            let maxWidth, maxHeight: Int
        }
        let plan: Plan = try await core.call(.videoUpscale, ["renderer": .string("metal")])
        guard plan.passes.count == 5, let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { throw Failure.unavailable }
        let library = try await device.makeLibrary(source: plan.passes.joined(separator: "\n"), options: nil)
        var stages: [MTLComputePipelineState] = []
        for index in plan.passes.indices {
            try Task.checkCancellation()
            guard let function = library.makeFunction(name: "anime4k_\(index)") else { throw Failure.unavailable }
            stages.append(try await device.makeComputePipelineState(function: function))
        }
        return Anime4K(queue, stages, plan.maxWidth, plan.maxHeight)
    }

    var device: MTLDevice { queue.device }
    private let queue: MTLCommandQueue
    private let stages: [MTLComputePipelineState]
    private let maxWidth, maxHeight: Int
    private var scratch: [MTLTexture] = []

    private init(_ queue: MTLCommandQueue, _ stages: [MTLComputePipelineState], _ maxWidth: Int, _ maxHeight: Int) {
        self.queue = queue
        self.stages = stages
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
    }

    func accepts(width: Int, height: Int) -> Bool {
        (1...maxWidth).contains(width) && (1...maxHeight).contains(height)
    }

    // Submit on one queue so adjacent frames can safely reuse the same two
    // half-float textures. A quality switch only reallocates them on size change.
    func encode(source: MTLTexture, target: MTLTexture) throws -> MTLCommandBuffer {
        let width = source.width, height = source.height
        guard accepts(width: width, height: height), target.width == width * 2, target.height == height * 2,
              let buffer = queue.makeCommandBuffer() else { throw Failure.frame }
        if scratch.first?.width != width || scratch.first?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                      width: width, height: height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            guard let a = device.makeTexture(descriptor: descriptor),
                  let b = device.makeTexture(descriptor: descriptor) else { throw Failure.frame }
            scratch = [a, b]
        }
        var input = source
        for (index, stage) in stages.enumerated() {
            guard let encoder = buffer.makeComputeCommandEncoder() else { throw Failure.frame }
            let last = index == stages.count - 1
            let output = last ? target : scratch[index % 2]
            encoder.setComputePipelineState(stage)
            encoder.setTexture(input, index: 0)
            encoder.setTexture(output, index: 1)
            if last { encoder.setTexture(source, index: 2) }
            let w = stage.threadExecutionWidth
            let h = min(8, stage.maxTotalThreadsPerThreadgroup / w)
            encoder.dispatchThreadgroups(MTLSize(width: (output.width + w - 1) / w, height: (output.height + h - 1) / h, depth: 1),
                                         threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
            encoder.endEncoding()
            input = output
        }
        return buffer
    }
}
