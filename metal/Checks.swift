import Foundation
import Metal
import AppKit

func checkSolver(_ gpu: Solver) throws {
    for scale in [1, 4, 6] {
        let scene = Scene(gpu, scale: scale)
        let steps = 5_000
        for step in 0..<steps {
            try scene.step()
            let values = scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            let state = scene.state.contents().assumingMemoryBound(to: SIMD2<Float>.self)
            for i in scene.initial.indices {
                let p = values[i]
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite, p.w.isFinite,
                      (0...1.6).contains(p.x), (0...1).contains(p.y),
                      state[i].x.isFinite, state[i].x > 0, state[i].y.isFinite
                else { throw Failure("Invalid particle \(i), scale \(scale), step \(step + 1)") }
            }
        }
        scene.reset()
        let values = scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for i in scene.initial.indices {
            guard values[i] == scene.initial[i] else { throw Failure("Reset failed at particle \(i)") }
        }
        try scene.step()
        let fresh = Scene(gpu, scale: scale)
        try fresh.step()
        let restarted = scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        let expected = fresh.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for i in scene.initial.indices {
            for component in 0..<4 {
                guard abs(restarted[i][component] - expected[i][component]) <= 1e-4 * max(1, abs(expected[i][component]))
                else { throw Failure("Post-reset trajectory mismatch at particle \(i)") }
            }
        }
        // Exercise the batched path used by the window, including buffer swaps.
        scene.reset()
        fresh.reset()
        let cmd = gpu.queue.makeCommandBuffer()!
        for _ in 0..<16 { scene.encodeStep(into: cmd) }
        cmd.commit()
        cmd.waitUntilCompleted()
        if let error = cmd.error { throw error }
        for _ in 0..<16 { try fresh.step() }
        let batched = scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        let separate = fresh.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for i in scene.initial.indices {
            for c in 0..<4 {
                guard abs(batched[i][c] - separate[i][c]) <= 1e-3 * max(1, abs(separate[i][c]))
                else { throw Failure("Batched trajectory mismatch at particle \(i)") }
            }
        }
        print("\(scene.initial.count) particles: 5,000 integration steps, bounds, finite state, reset, and batched steps passed.")
    }
    try checkPhysicalFixtures(gpu)
    try checkDemoStability(gpu)
    try checkScenarios(gpu)
}

func checkPhysicalFixtures(_ gpu: Solver) throws {
    func require(_ condition: Bool,_ message: String) throws {
        if !condition { throw Failure(message) }
    }
    func scene(_ particles: [SIMD4<Float>],gravity: SIMD2<Float> = .zero) -> Scene {
        let result = Scene(gpu,scale: 1,particles: particles)
        result.gravity = gravity
        return result
    }
    var fullTank = [SIMD4<Float>]()
    for y in 0..<25 { for x in 0..<40 {
        fullTank.append(SIMD4((Float(x)+0.5)*0.04,(Float(y)+0.5)*0.04,0,0))
    } }
    let resting = scene(fullTank)
    try resting.step()
    let rho = resting.state.contents().assumingMemoryBound(to: SIMD2<Float>.self)
    let still = resting.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
    for i in fullTank.indices {
        try require(abs(rho[i].x-1000)<0.5,"GPU wall/corner kernel support is incomplete")
        try require(sqrt(still[i].z*still[i].z+still[i].w*still[i].w)<0.002,"GPU resting tank accelerated without gravity")
    }
    let fall = scene([SIMD4(0.8,0.7,0,0)],gravity: SIMD2(0,-9.81))
    var expectedY: Float = 0.7,expectedV: Float = 0
    for _ in 0..<100 {
        try fall.step()
        expectedV -= 9.81*fall.timeStep
        expectedY += expectedV*fall.timeStep
    }
    let falling = fall.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)[0]
    try require(abs(falling.y-expectedY)<2e-5 && abs(falling.w-expectedV)<2e-5,"GPU free-fall mismatch")
    for axis in 0..<2 { for side in 0..<2 {
        var p = SIMD4<Float>(0.8,0.5,1.25,1.25)
        let bound: Float = axis==0 ? 1.6 : 1
        p[axis] = side==0 ? 0.02001 : bound-0.02001
        p[axis+2] = side==0 ? -4 : 4
        let impact = scene([p])
        try impact.step()
        let after = impact.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)[0]
        try require(after[axis]>=0.02 && after[axis]<=bound-0.02,"GPU wall penetration")
        try require(side==0 ? after[axis+2]>=0 : after[axis+2]<=0,"GPU wall-normal collision response failed")
        try require(abs(after[3-axis]-1.25)<1e-5,"GPU free-slip wall changed tangential motion")
        try require(after.z*after.z+after.w*after.w<=p.z*p.z+p.w*p.w,"GPU collision added kinetic energy")
    } }
    let pair = scene([SIMD4(0.78,0.5,1,0.2),SIMD4(0.82,0.5,-1,-0.2)])
    try pair.step()
    let moving = pair.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
    let momentum = SIMD2(moving[0].z+moving[1].z,moving[0].w+moving[1].w)
    try require(abs(momentum.x)+abs(momentum.y)<1e-5,"GPU pair forces did not conserve momentum")
    let energy = moving[0].z*moving[0].z+moving[0].w*moving[0].w+moving[1].z*moving[1].z+moving[1].w*moving[1].w
    try require(energy<2.08,"GPU viscosity did not dissipate energy")
    let fast = scene([SIMD4(0.8,0.5,100,0)])
    try fast.prepareTimeStep()
    try require(fast.timeStep<Scene.stableStep(fast.spacing),"GPU CFL step did not respond to high velocity")
    let constrainedStep = fast.timeStep
    try fast.prepareTimeStep()
    try require(fast.timeStep == constrainedStep,"Preparing a frame without advancing lost the CFL velocity bound")
    fast.reset()
    try fast.prepareTimeStep()
    try require(fast.timeStep<Scene.stableStep(fast.spacing),"GPU reset lost initial velocity for CFL")
    var cluster = [SIMD4<Float>]()
    for y in 0..<3 { for x in 0..<3 { cluster.append(SIMD4(0.78+Float(x)*0.02,0.48+Float(y)*0.02,0,0)) } }
    let compressed = scene(cluster)
    try compressed.step()
    let pressureState = compressed.state.contents().assumingMemoryBound(to: SIMD2<Float>.self)
    let expanded = compressed.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
    var pressureMomentum = SIMD2<Float>.zero
    var maximumDensity: Float = 0
    for i in cluster.indices {
        pressureMomentum += SIMD2(expanded[i].z,expanded[i].w)
        maximumDensity = max(maximumDensity,pressureState[i].x)
    }
    try require(maximumDensity>1000 && abs(pressureMomentum.x)+abs(pressureMomentum.y)<0.001,"GPU pressure forces did not conserve momentum")
    let pool = scene(Array(fullTank.prefix(400)),gravity: SIMD2(0,-9.81))
    var poolTime = 0.0
    while poolTime<2 {
        try pool.prepareTimeStep()
        let cmd = gpu.queue.makeCommandBuffer()!
        for _ in 0..<32 { pool.encodeStep(into: cmd) }
        cmd.commit(); cmd.waitUntilCompleted()
        if let error = cmd.error { throw error }
        poolTime += Double(pool.timeStep)*32
    }
    let settled = pool.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
    var meanY = 0.0,velocitySquared = 0.0
    for i in pool.initial.indices {
        meanY += Double(settled[i].y)
        velocitySquared += Double(settled[i].z*settled[i].z+settled[i].w*settled[i].w)
    }
    meanY /= Double(pool.initial.count)
    let rms = sqrt(velocitySquared/Double(pool.initial.count))
    try require(abs(meanY-0.2)<0.005 && rms<0.05,"GPU hydrostatic pool failed to settle near its initial volume")
    print("GPU physics: wall/corner density, free fall, collision energy, free slip, momentum, viscosity, adaptive CFL and hydrostatic settling passed (height \(meanY), RMS speed \(rms) m/s).")
}

func checkDemoStability(_ gpu: Solver) throws {
    for scale in [2,4,6] {
        let scene = Scene(gpu,scale: scale,demoColumn: true)
        var peakSpeed: Float = 0, peakDensity: Float = 0
        var simulated = 0.0
        while simulated<6 {
            try scene.prepareTimeStep()
            let batch = min(32,max(1,Int(ceil((6-simulated)/Double(scene.timeStep)))))
            let cmd = gpu.queue.makeCommandBuffer()!
            for _ in 0..<batch { scene.encodeStep(into: cmd) }
            cmd.commit(); cmd.waitUntilCompleted()
            if let error = cmd.error { throw error }
            let particles = scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            let state = scene.state.contents().assumingMemoryBound(to: SIMD2<Float>.self)
            let radius = 0.5*scene.spacing
            for i in scene.initial.indices {
                let p = particles[i]
                let speed = sqrt(p.z*p.z+p.w*p.w)
                guard p.x.isFinite, p.y.isFinite, speed.isFinite,
                      (radius...1.6-radius).contains(p.x), (radius...1-radius).contains(p.y), speed<12,
                      state[i].x.isFinite, state[i].x>0, state[i].x<1250
                else { throw Failure("Demo instability at particle \(i), scale \(scale): \(p), density \(state[i].x)") }
                peakSpeed = max(peakSpeed,speed)
                peakDensity = max(peakDensity,state[i].x)
            }
            simulated += Double(batch)*Double(scene.timeStep)
        }
        print("Demo \(scene.initial.count) particles: 6 seconds, finite state and wall clearance passed; peak \(peakSpeed) m/s, density \(peakDensity).")
    }
}

func checkScenarios(_ gpu: Solver) throws {
    func require(_ value: Bool,_ message: String) throws {
        if !value { throw Failure(message) }
    }
    for scenario in DemoScenario.allCases {
        for scale in [1,2,3,4,6] {
            let points = scenario.particles(scale: scale)
            let spacing = scenario.spacing(scale: scale), radius = 0.5*spacing
            try require(points.count == 96*scale*scale,"Wrong particle count for \(scenario.title)")
            let columns = Int(ceil(1.6/spacing))+2
            var cells = [Int: [SIMD2<Float>]]()
            for p in points {
                try require(p.x.isFinite && p.y.isFinite && p.z == 0 && p.w == 0,
                            "Invalid initial state in \(scenario.title)")
                try require(p.x>=radius-1e-6 && p.x<=1.6-radius+1e-6 && p.y>=radius-1e-6 && p.y<=1-radius+1e-6,
                            "Initial particle outside tank in \(scenario.title)")
                let cx = Int(p.x/spacing),cy = Int(p.y/spacing)
                for y in max(0,cy-1)...cy+1 { for x in max(0,cx-1)...min(columns-1,cx+1) {
                    for neighbor in cells[y*columns+x] ?? [] {
                        let dx = p.x-neighbor.x,dy = p.y-neighbor.y
                        try require(dx*dx+dy*dy>=0.95*spacing*spacing,"Overlapping seeds in \(scenario.title)")
                    }
                } }
                cells[cy*columns+cx,default: []].append(SIMD2(p.x,p.y))
            }
            if scenario == .waveCollision {
                for i in stride(from: 0,to: points.count,by: 2) {
                    try require(abs(points[i].x+points[i+1].x-1.6)<1e-5 && points[i].y == points[i+1].y,
                                "Wave columns are not mirror symmetric")
                }
            }
            for sample in 0...60 {
                let g = scenario.acceleration(at: Double(sample)/10)
                try require(g.x.isFinite && abs(g.x)<=1.60001 && g.y == -9.81,"Invalid scenario acceleration")
                if scenario != .sloshing { try require(g.x == 0,"Unexpected forcing in an unforced scene") }
            }
        }
    }
    print("All scenario seeds: exact particle counts, clearance, separation, symmetry, and bounded forcing passed.")
    for scenario in [DemoScenario.waveCollision,.poolSplash,.sloshing] {
        for scale in [2,6] {
            let scene = scenario.makeScene(gpu,scale: scale)
            var time = 0.0
            var peakSpeed: Float = 0,peakDensity: Float = 0,maximumShift: Float = 0
            var checkedFall = false
            while time<6 {
                try scene.prepareTimeStep()
                let batch = min(32,max(1,Int(ceil((6-time)/Double(scene.timeStep)))))
                let cmd = gpu.queue.makeCommandBuffer()!
                for step in 0..<batch {
                    scene.gravity = scenario.acceleration(at: time+Double(step)*Double(scene.timeStep))
                    scene.encodeStep(into: cmd)
                }
                cmd.commit(); cmd.waitUntilCompleted()
                if let error = cmd.error { throw error }
                time += Double(batch)*Double(scene.timeStep)
                let particles = scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
                let states = scene.state.contents().assumingMemoryBound(to: SIMD2<Float>.self)
                let radius = 0.5*scene.spacing
                var centerX: Float = 0
                for i in scene.initial.indices {
                    let p = particles[i],rho = states[i].x
                    let speed = sqrt(p.z*p.z+p.w*p.w)
                    try require(p.x.isFinite && p.y.isFinite && speed.isFinite && rho.isFinite && rho>0 && rho<1250,
                                "Invalid state in \(scenario.title), refinement \(scale), t=\(time), density=\(rho)")
                    try require((radius...1.6-radius).contains(p.x) && (radius...1-radius).contains(p.y) && speed<12,
                                "Escape or unstable velocity in \(scenario.title), t=\(time), speed=\(speed)")
                    centerX += p.x
                    peakSpeed = max(peakSpeed,speed); peakDensity = max(peakDensity,rho)
                }
                centerX /= Float(scene.initial.count)
                maximumShift = max(maximumShift,abs(centerX-0.8))
                if scenario == .waveCollision {
                    try require(abs(centerX-0.8)<0.06,"Opposing waves lost overall symmetry")
                }
                if scenario == .poolSplash && !checkedFall && time>=0.1 {
                    let poolCount = 72*scale*scale
                    var meanY = 0.0
                    for i in poolCount..<scene.initial.count { meanY += Double(particles[i].y) }
                    meanY /= Double(scene.initial.count-poolCount)
                    try require(abs(meanY-(0.72-4.905*time*time))<0.003,"Splash drop did not follow free fall before impact")
                    checkedFall = true
                }
            }
            if scenario == .sloshing { try require(maximumShift>0.03,"Sloshing did not move the water") }
            if scenario == .poolSplash { try require(checkedFall,"Splash free-fall check did not run") }
            print("\(scenario.title), \(scene.initial.count) particles: 6 s passed; peak speed \(peakSpeed), density \(peakDensity), COM shift \(maximumShift).")
        }
    }
}

// Runs against the actual AppKit window and GPU renderer, then exits.
final class DemoSmokeTest {
    unowned let demo: DemoController
    var stage = 0
    var pausedSteps = 0
    var clockStarted: Double?
    var clockSimulation = 0.0
    var scenarioTestIndex = 1
    var capturePassed = false
    var frozenFrame: [UInt8]?
    var savePreview = true
    let previewSteps: Int?
    let destination: URL?
    var watchdog: Timer?

    init(_ demo: DemoController, previewSteps: Int? = nil,destination: URL? = nil) {
        self.demo = demo
        self.previewSteps = previewSteps
        self.destination = destination
        demo.frameObserver = { [weak self] in self?.frameCompleted() }
        watchdog = Timer.scheduledTimer(withTimeInterval: max(25,Double(previewSteps ?? 0)*0.012+5), repeats: false) { _ in
            fputs("Demo smoke test timed out\n", stderr)
            exit(1)
        }
    }

    func require(_ condition: Bool, _ message: String) {
        if !condition { fputs("Demo smoke test: \(message)\n", stderr); exit(1) }
    }

    func shortcut(_ key: String, modifiers: NSEvent.ModifierFlags, code: UInt16) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: demo.window.windowNumber,
            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
        require(NSApp.mainMenu?.performKeyEquivalent(with: event) == true, "Keyboard shortcut failed")
    }

    func frameCompleted() {
        if let previewSteps = previewSteps {
            if stage == 0 && demo.simulationTime >= Double(previewSteps)*0.001 {
                demo.togglePause()
                demo.view.framebufferOnly = false
                demo.frameCapture = { [weak self] texture, cmd in self?.capture(texture, into: cmd) }
                stage = 1
            } else if stage == 1 && capturePassed {
                watchdog?.invalidate()
                print("Preview captured after \(demo.simulationSteps) steps.")
                NSApp.terminate(nil)
            }
            return
        }
        switch stage {
        case 0:
            guard demo.simulationSteps > 0 else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard let started = clockStarted else {
                clockStarted = now
                clockSimulation = demo.simulationTime
                return
            }
            let elapsed = now-started
            guard elapsed>=0.5 else { return }
            require(demo.playbackRate == 0.25,"Default playback is not quarter speed")
            require(demo.simulationTime-clockSimulation<=elapsed*0.25+0.01,"Playback advanced faster than the selected real-time rate")
            print("Playback clock: \(demo.simulationTime-clockSimulation) simulated seconds in \(elapsed) wall seconds at ¼×.")
            demo.pauseButton.performClick(nil)
            require(demo.paused, "Pause button failed")
            pausedSteps = demo.simulationSteps
        case 1:
            require(demo.simulationSteps == pausedSteps, "Time advanced while paused")
            demo.viscositySlider.doubleValue = -2
            demo.viscositySlider.sendAction(demo.viscositySlider.action, to: demo.viscositySlider.target)
            require(abs(demo.scene.viscosity-0.01)<0.000001, "Viscosity slider failed")
            demo.resetButton.performClick(nil)
        case 2:
            require(demo.paused && demo.simulationSteps == 0, "Reset did not preserve pause and zero time")
            require(abs(demo.scene.viscosity-0.01)<0.000001, "Replay lost viscosity")
            demo.viscositySlider.doubleValue = -3
            demo.changeViscosity()
            let values = demo.scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            require(demo.scene.initial.indices.allSatisfy { values[$0] == demo.scene.initial[$0] },
                    "Window reset did not restore particle state")
            demo.view.framebufferOnly = false
            demo.frameCapture = { [weak self] texture, cmd in self?.capture(texture, into: cmd) }
        case 3:
            guard capturePassed else { return }
            shortcut(" ", modifiers: [], code: 49)
            require(!demo.paused, "Resume button failed")
        case 4:
            guard demo.simulationSteps > 0 else { return }
            demo.counts.selectItem(at: 0)
            NSApp.sendAction(demo.counts.action!, to: demo.counts.target, from: demo.counts)
        case 5:
            require(demo.scene.initial.count == 384 && demo.simulationSteps == 0,
                    "Particle count change did not reset the scene")
            demo.window.setContentSize(NSSize(width: 1100, height: 790))
        case 6:
            require(demo.view.drawableSize.width > 0 && demo.view.drawableSize.height > 0,
                    "Resized window has no drawable")
            shortcut("r", modifiers: .command, code: 15)
        case 7:
            require(!demo.paused && demo.simulationSteps == 0, "Running reset failed")
            demo.renderMode.selectedSegment = 1
            NSApp.sendAction(demo.renderMode.action!,to: demo.renderMode.target,from: demo.renderMode)
            demo.view.pointerChanged?(SIMD2<Float>(0.12,0.12),SIMD2<Float>(1,2))
        case 8:
            guard demo.simulationSteps > 0 else { return }
            let baseline = Scene(demo.gpu,scale: 2,timeStep: demo.scene.timeStep,demoColumn: true)
            do { for _ in 0..<demo.simulationSteps { try baseline.step() } }
            catch { require(false,"Interaction baseline failed: \(error)") }
            let actual = demo.scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            let expected = baseline.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            var difference: Float = 0
            for i in demo.scene.initial.indices {
                require(actual[i].z.isFinite && actual[i].w.isFinite,"Stirring produced invalid velocity")
                difference = max(difference,abs(actual[i].z-expected[i].z)+abs(actual[i].w-expected[i].w))
            }
            require(difference > 0.01,"Stirring did not affect the particles")
            demo.view.pointerChanged?(nil,.zero)
            demo.speed.selectedSegment = 0
            demo.accumulator = 0.01
            NSApp.sendAction(demo.speed.action!,to: demo.speed.target,from: demo.speed)
            require(demo.accumulator == 0,"Playback speed change did not reset the clock")
        case 9:
            require(demo.pointer == nil,"Pointer stayed active after release")
            demo.renderMode.selectedSegment = 0
        case 10:
            demo.loop.state = .off
            demo.simulationTime = 6.01
        case 11:
            require(demo.simulationTime>6,"Loop disabled but the scene restarted")
            demo.loop.state = .on
        case 12:
            require(demo.simulationSteps == 0,"Loop did not restart the scene")
            let looped = demo.scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            require(demo.scene.initial.indices.allSatisfy { looped[$0] == demo.scene.initial[$0] },"Loop did not restore the initial column")
            // Put particles directly on every wall and corner. Their rendered
            // radii must stay inside the same boundary as the surface view.
            demo.togglePause()
            let contacts = demo.scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            let perSide = demo.scene.initial.count/4
            for i in demo.scene.initial.indices {
                let t = Float(i%perSide)/Float(perSide-1)
                let point: SIMD2<Float>
                switch i/perSide {
                case 0: point = SIMD2(0,t)
                case 1: point = SIMD2(1.6,t)
                case 2: point = SIMD2(1.6*t,0)
                default: point = SIMD2(1.6*t,1)
                }
                contacts[i] = SIMD4(point.x,point.y,0,0)
            }
            demo.renderMode.selectedSegment = 1
            demo.changeRenderMode()
            savePreview = false
            capturePassed = false
            demo.frameCapture = { [weak self] texture,cmd in self?.capture(texture,into: cmd) }
        case 13:
            guard capturePassed else { return }
            demo.scenarioPicker.selectItem(at: scenarioTestIndex)
            NSApp.sendAction(demo.scenarioPicker.action!,to: demo.scenarioPicker.target,from: demo.scenarioPicker)
        case 14:
            require(demo.scenario == DemoScenario.allCases[scenarioTestIndex],"Scenario selection was not applied")
            require(demo.paused && demo.simulationTime == 0 && demo.scene.initial.count == 384,"Scenario change lost pause, resolution, or reset time")
            require(demo.playbackRate == 0.25 && demo.renderMode.selectedSegment == 1 && demo.loop.state == .on,"Scenario change lost playback/render settings")
            let resetState = demo.scene.particles.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            require(demo.scene.initial.indices.allSatisfy { resetState[$0] == demo.scene.initial[$0] },"Scenario did not load its initial particle state")
            demo.scene.gravity = SIMD2(3,-8)
            demo.resetButton.performClick(nil)
        case 15:
            require(demo.simulationTime == 0 && demo.scene.gravity == demo.scenario.acceleration(at: 0),"Replay did not reset scenario forcing")
            demo.counts.selectItem(at: 1)
            NSApp.sendAction(demo.counts.action!,to: demo.counts.target,from: demo.counts)
        case 16:
            require(demo.scenario == DemoScenario.allCases[scenarioTestIndex] && demo.scene.initial.count == 864 && demo.paused,
                    "Changing resolution lost the scenario or pause state")
            scenarioTestIndex += 1
            if scenarioTestIndex<DemoScenario.allCases.count {
                demo.counts.selectItem(at: 0)
                NSApp.sendAction(demo.counts.action!,to: demo.counts.target,from: demo.counts)
                demo.scenarioPicker.selectItem(at: scenarioTestIndex)
                NSApp.sendAction(demo.scenarioPicker.action!,to: demo.scenarioPicker.target,from: demo.scenarioPicker)
                stage = 14
                return
            }
            shortcut("4",modifiers: .command,code: 21)
        case 17:
            require(demo.scenario == .sloshing && demo.simulationTime == 0,"Scenario keyboard shortcut did not replay the selected scene")
            demo.pauseButton.performClick(nil)
        case 18:
            guard demo.simulationTime>0.1 else { return }
            let expected = demo.scenario.acceleration(at: demo.simulationTime-Double(demo.scene.timeStep))
            require(demo.scene.gravity.x>0.03 && abs(demo.scene.gravity.x-expected.x)<0.001,"Window sloshing force did not follow simulated time")
            watchdog?.invalidate()
            print("Demo window: controls, clipping, scenario switching/replay, settings preservation, resolution changes, shortcuts, and sloshing passed.")
            NSApp.terminate(nil)
        default: break
        }
        stage += 1
    }

    func checkContainer(_ pixels: UnsafeMutablePointer<UInt8>,width: Int,height: Int) {
        let projection = demo.view.projection
        let left = Float(width)*(1-projection.x)*0.5
        let right = Float(width)-left
        let top = Float(height)*(1-projection.y)*0.5
        let bottom = Float(height)-top
        let scale = Float(demo.window.backingScaleFactor)
        func color(_ x: Float,_ y: Float) -> [Int] {
            let px = min(width-1,max(0,Int(x))), py = min(height-1,max(0,Int(y)))
            let index = (py*width+px)*4
            return [Int(pixels[index]),Int(pixels[index+1]),Int(pixels[index+2])]
        }
        let middle = 1.5*scale
        for (x,y) in [(left-middle,Float(height)/2),(right+middle,Float(height)/2),
                       (Float(width)/2,top-middle),(Float(width)/2,bottom+middle)] {
            let actual = color(x,y), expected = [32,48,65]
            require(zip(actual,expected).allSatisfy { abs($0-$1)<=10 },"Container frame is missing or covered by water")
        }
        let gap = 3*scale+2
        for i in 0...100 {
            let t = Float(i)/100
            for (x,y) in [(left-gap,top+(bottom-top)*t),(right+gap,top+(bottom-top)*t),
                           (left+(right-left)*t,top-gap),(left+(right-left)*t,bottom+gap)] {
                let rgb = color(x,y)
                require(rgb[0]<30 && rgb[1]<40 && rgb[2]<55,"Water or particles leaked outside the container")
            }
        }
    }

    func capture(_ texture: MTLTexture, into cmd: MTLCommandBuffer) {
        demo.frameCapture = nil
        let width = texture.width, height = texture.height
        let rowBytes = (width * 4 + 255) & ~255
        let buffer = demo.gpu.device.makeBuffer(length: rowBytes * height, options: .storageModeShared)!
        let blit = cmd.makeBlitCommandEncoder()!
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: rowBytes,
                  destinationBytesPerImage: rowBytes * height)
        blit.endEncoding()
        cmd.addCompletedHandler { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32)!
                let input = buffer.contents().assumingMemoryBound(to: UInt8.self)
                let output = bitmap.bitmapData!
                var waterPixels = 0
                for y in 0..<height {
                    for x in 0..<width {
                        let src = y * rowBytes + x * 4, dst = (y * width + x) * 4
                        output[dst] = input[src + 2]
                        output[dst + 1] = input[src + 1]
                        output[dst + 2] = input[src]
                        output[dst + 3] = 255
                        if input[src] > 90 && input[src + 1] > 70 && input[src + 2] < 150 { waterPixels += 1 }
                    }
                }
                self.require(waterPixels > 100, "Rendered frame contains no visible water")
                self.checkContainer(output,width: width,height: height)
                let bytes = UnsafeBufferPointer(start: output,count: width*height*4)
                if let previous = self.frozenFrame {
                    self.require(previous.elementsEqual(bytes),"Water or foam changed while paused")
                    self.frozenFrame = nil
                } else {
                    self.frozenFrame = Array(bytes)
                    self.demo.frameCapture = { [weak self] texture,cmd in self?.capture(texture,into: cmd) }
                    return
                }
                if self.savePreview, let url = self.destination {
                    do {
                        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
                        let root = self.demo.window.contentView!
                        let chrome = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
                        root.cacheDisplay(in: root.bounds, to: chrome)
                        let image = NSImage(size: root.bounds.size)
                        image.lockFocus()
                        NSColor(hex: 0x0B121B).setFill()
                        root.bounds.fill()
                        chrome.draw(in: root.bounds)
                        bitmap.draw(in: self.demo.view.convert(self.demo.view.bounds, to: root))
                        image.unlockFocus()
                        let full = NSBitmapImageRep(data: image.tiffRepresentation!)!
                        try full.representation(using: .png, properties: [:])!.write(
                            to: url.deletingPathExtension().appendingPathExtension("window.png"))
                    } catch { self.require(false, "Could not save preview: \(error)") }
                }
                self.capturePassed = true
            }
        }
    }
}
