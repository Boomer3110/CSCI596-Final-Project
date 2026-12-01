import Foundation
import Metal

struct Failure: Error, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
}

func shaderSource(_ name: String) throws -> String {
    let url = Bundle.main.url(forResource: name, withExtension: "metal")
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("\(name).metal")
    return try String(contentsOf: url, encoding: .utf8)
}

final class Solver {
    let queue: MTLCommandQueue
    let insert, density, integrate: MTLComputePipelineState
    let device: MTLDevice

    init() throws {
        guard let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue()
        else { throw Failure("No Metal GPU available") }
        device = gpu
        queue = q
        let source = try shaderSource("solver")
        let library = try gpu.makeLibrary(source: source, options: nil)
        func pipeline(_ mode: Bool) throws -> MTLComputePipelineState {
            var flag = mode
            let constants = MTLFunctionConstantValues()
            constants.setConstantValue(&flag, type: .bool, index: 0)
            let fn = try library.makeFunction(name: "solve", constantValues: constants)
            return try gpu.makeComputePipelineState(function: fn)
        }
        insert = try gpu.makeComputePipelineState(function: library.makeFunction(name: "insertParticles")!)
        density = try pipeline(false)
        integrate = try pipeline(true)
    }
}

final class Scene {
    let gpu: Solver
    let initial: [SIMD4<Float>]
    var spacing: Float
    private(set) var timeStep: Float
    let maximumTimeStep: Float
    var viscosity: Float = 0.001
    var gravity = SIMD2<Float>(0,-9.81)
    let maximumSpeed: MTLBuffer
    let initialMaximumSpeed: Float
    private var clearSpeedOnNextStep = true
    var dims: SIMD2<UInt32>
    var particles, next: MTLBuffer
    let heads, links, state: MTLBuffer

    init(_ gpu: Solver, scale: Int, timeStep: Float? = nil, demoColumn: Bool = false, particles seed: [SIMD4<Float>]? = nil, spacing customSpacing: Float? = nil) {
        self.gpu = gpu
        let s = customSpacing ?? Float(demoColumn ? 0.07 : 0.04)/Float(scale)
        spacing = s
        maximumTimeStep = timeStep ?? 0.0005
        self.timeStep = min(maximumTimeStep,Scene.stableStep(s))
        maximumSpeed = gpu.device.makeBuffer(length: 4,options: .storageModeShared)!
        maximumSpeed.contents().storeBytes(of: UInt32(0),as: UInt32.self)
        dims = SIMD2(UInt32(ceil(Float(1.6)/(2.5*s))), UInt32(ceil(1/(2.5*s))))
        var values = [SIMD4<Float>]()
        for y in 1...(12*scale) {
            for x in 1...(8*scale) { values.append(SIMD4((Float(x)-0.5)*s,(Float(y)-0.5)*s,0,0)) }
        }
        if let seed = seed { values = seed }
        initial = values
        let speed = values.reduce(Float(0)) { maximum,p in max(maximum,sqrt(p.z*p.z+p.w*p.w)) }
        initialMaximumSpeed = speed
        maximumSpeed.contents().storeBytes(of: speed,as: Float.self)
        func buffer(_ bytes: Int) -> MTLBuffer {
            gpu.device.makeBuffer(length: bytes, options: .storageModeShared)!
        }
        particles = gpu.device.makeBuffer(bytes: values, length: values.count*16, options: .storageModeShared)!
        next = buffer(values.count*16)
        heads = buffer(Int(dims.x*dims.y)*4)
        links = buffer(values.count*4)
        state = buffer(values.count*8)
    }

    static func stableStep(_ spacing: Float,_ speed: Float = 0, viscosity: Float = 0.001) -> Float {
        let h = 2.5*spacing
        return min(0.0005,0.2*h/(40+max(12,speed+2)),0.125*h*h/viscosity)
    }

    // Read a four-byte aggregate after completion, never the particle buffer.
    // The next frame uses a conservative acoustic CFL bound for its substeps.
    func prepareTimeStep() throws {
        let speed = maximumSpeed.contents().load(as: Float.self)
        guard speed.isFinite else { throw Failure("Non-finite particle velocity") }
        timeStep = min(maximumTimeStep,Scene.stableStep(spacing,speed,viscosity: viscosity))
        clearSpeedOnNextStep = true
    }

    // Call only after any outstanding GPU work using this scene has finished.
    func reset() {
        maximumSpeed.contents().storeBytes(of: initialMaximumSpeed,as: Float.self)
        timeStep = min(maximumTimeStep,Scene.stableStep(spacing,initialMaximumSpeed,viscosity: viscosity))
        clearSpeedOnNextStep = true
        initial.withUnsafeBytes { bytes in
            particles.contents().copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
        }
    }

    // All compute passes and rendering can share one ordered command buffer.
    func encodeStep(into cmd: MTLCommandBuffer) {
        let clear = cmd.makeBlitCommandEncoder()!
        clear.fill(buffer: heads, range: 0..<heads.length, value: 255)
        if clearSpeedOnNextStep {
            clear.fill(buffer: maximumSpeed,range: 0..<4,value: 0)
            clearSpeedOnNextStep = false
        }
        clear.endEncoding()
        for pipeline in [gpu.insert, gpu.density, gpu.integrate] {
            let encoder = cmd.makeComputeCommandEncoder()!
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(particles, offset: 0, index: 0)
            encoder.setBuffer(heads, offset: 0, index: 1)
            encoder.setBuffer(links, offset: 0, index: 2)
            encoder.setBytes(&dims, length: 8, index: 3)
            encoder.setBytes(&spacing, length: 4, index: 4)
            encoder.setBuffer(state, offset: 0, index: 5)
            encoder.setBuffer(next, offset: 0, index: 6)
            var dt = timeStep
            encoder.setBytes(&dt, length: 4, index: 7)
            encoder.setBytes(&gravity, length: 8, index: 8)
            encoder.setBuffer(maximumSpeed,offset: 0,index: 9)
            encoder.setBytes(&viscosity,length: 4,index: 10)
            encoder.dispatchThreads(MTLSize(width: initial.count,height: 1,depth: 1),
                threadsPerThreadgroup: MTLSize(width: pipeline.threadExecutionWidth,height: 1,depth: 1))
            encoder.endEncoding()
        }
        swap(&particles, &next)
    }

    func step() throws {
        try prepareTimeStep()
        let cmd = gpu.queue.makeCommandBuffer()!
        encodeStep(into: cmd)
        cmd.commit()
        cmd.waitUntilCompleted()
        if let error = cmd.error { throw error }
    }
}
