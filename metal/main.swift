import Foundation
import Metal

do {
    let gpu = try Solver()
    switch CommandLine.arguments.dropFirst().first ?? "demo" {
    case "device":
        print(gpu.device.name)
    case "demo":
        let name = CommandLine.arguments.count>2 ? CommandLine.arguments[2] : "dam-break"
        guard let scenario = DemoScenario(rawValue: name) else { throw Failure("Unknown scenario: \(name)") }
        try runDemo(gpu,scenario: scenario)
    case "preview":
        guard (4...5).contains(CommandLine.arguments.count),
              let steps = Int(CommandLine.arguments[2]), (0...5000).contains(steps),
              let scenario = DemoScenario(rawValue: CommandLine.arguments.count==5 ? CommandLine.arguments[4] : "dam-break")
        else { throw Failure("Usage: FluidDemo preview MILLISECONDS OUTPUT.png [dam-break|wave-collision|pool-splash|sloshing]") }
        try runDemo(gpu,previewSteps: steps,scenario: scenario,previewDestination: URL(fileURLWithPath: CommandLine.arguments[3]))
    case "smoke-test":
        let destination = CommandLine.arguments.count==3 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil
        try runDemo(gpu,smokeTest: true,previewDestination: destination)
    case "check-scenarios":
        try checkScenarios(gpu)
    case "check":
        try checkSolver(gpu)
    case "snapshot":
        let value = CommandLine.arguments.count == 5 ? Float(CommandLine.arguments[4]) : 0.001
        guard (4...5).contains(CommandLine.arguments.count), let viscosity = value,
              (0.0001...0.1).contains(viscosity),
              let steps = Int(CommandLine.arguments[2]), (0...100_000).contains(steps),
              let scale = Int(CommandLine.arguments[3]), (1...6).contains(scale)
        else { throw Failure("Usage: FluidDemo snapshot STEPS(0...100000) SCALE(1...6) [VISCOSITY 0.0001...0.1]") }
        let scene = Scene(gpu, scale: scale)
        scene.viscosity = viscosity
        for _ in 0..<steps { try scene.step() }
        print("id,x,y,vx,vy")
        let values = scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for i in scene.initial.indices {
            let p = values[i]
            print("\(i),\(p.x),\(p.y),\(p.z),\(p.w)")
        }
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
    default: throw Failure("Use demo, reference, benchmark, check, smoke-test, preview MILLISECONDS OUTPUT.png, or snapshot STEPS SCALE")
    }
} catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
