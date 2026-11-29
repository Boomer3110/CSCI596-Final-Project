import Foundation
import Metal

struct Failure: Error { let message: String; init(_ message: String) { self.message = message } }

final class Solver {
    let queue: MTLCommandQueue
    let insert, density, integrate: MTLComputePipelineState
    let device: MTLDevice

    init() throws {
        guard let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue()
        else { throw Failure("No Metal GPU available") }
        device = gpu
        queue = q
        let source = try String(contentsOfFile: "metal/solver.metal", encoding: .utf8)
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
    var dims: SIMD2<UInt32>
    var particles, next: MTLBuffer
    let heads, links, state: MTLBuffer

    init(_ gpu: Solver, scale: Int) {
        self.gpu = gpu
        let s = Float(0.04)/Float(scale)
        spacing = s
        dims = SIMD2(UInt32(ceil(Float(1.6)/(2*s))), UInt32(ceil(1/(2*s))))
        var values = [SIMD4<Float>]()
        for y in 1...(12*scale) {
            for x in 1...(8*scale) { values.append(SIMD4(Float(x)*s,Float(y)*s,0,0)) }
        }
        initial = values
        func buffer(_ bytes: Int) -> MTLBuffer {
            gpu.device.makeBuffer(length: bytes, options: .storageModeShared)!
        }
        particles = gpu.device.makeBuffer(bytes: values, length: values.count*16, options: .storageModeShared)!
        next = buffer(values.count*16)
        heads = buffer(Int(dims.x*dims.y)*4)
        links = buffer(values.count*4)
        state = buffer(values.count*8)
    }

    func step() throws {
        let cmd = gpu.queue.makeCommandBuffer()!
        let clear = cmd.makeBlitCommandEncoder()!
        clear.fill(buffer: heads, range: 0..<heads.length, value: 255)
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
            encoder.dispatchThreads(MTLSize(width: initial.count,height: 1,depth: 1),
                threadsPerThreadgroup: MTLSize(width: pipeline.threadExecutionWidth,height: 1,depth: 1))
            encoder.endEncoding()
        }
        cmd.commit()
        cmd.waitUntilCompleted()
        if let error = cmd.error { throw error }
        swap(&particles,&next)
    }
}

do {
    let gpu = try Solver()
    switch CommandLine.arguments.last {
    case "reference":
        let scene = Scene(gpu, scale: 1)
        try scene.step()
        print("id,x0,y0,density0,x1,y1,vx1,vy1")
        let values = scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        let states = scene.state.contents().assumingMemoryBound(to: SIMD2<Float>.self)
        for (i,p) in scene.initial.enumerated() {
            let v = values[i]
            print("\(i),\(p.x),\(p.y),\(states[i].x),\(v.x),\(v.y),\(v.z),\(v.w)")
        }
    case "benchmark":
        print("particles,metal_grid_ms")
        for scale in [1,2,3,4,6] {
            var trials = [Double]()
            for _ in 0..<5 {
                let scene = Scene(gpu, scale: scale)
                for _ in 0..<3 { try scene.step() }
                let start = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<10 { try scene.step() }
                trials.append(Double(DispatchTime.now().uptimeNanoseconds-start)/1e7)
            }
            print("\(96*scale*scale),\(trials.sorted()[2])")
        }
    default: throw Failure("Use reference or benchmark")
    }
} catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
