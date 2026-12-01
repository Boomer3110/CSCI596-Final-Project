import AppKit
import MetalKit

final class DemoController: NSObject, NSApplicationDelegate, MTKViewDelegate {
    let gpu: Solver
    var scene: Scene
    let background, water, splats, containerFrame: MTLRenderPipelineState
    let stir, smoothH, smoothV, opticalPipeline: MTLComputePipelineState
    var field, smoothed, optical, previousOptical: MTLTexture?
    var window: NSWindow!
    var view: FluidCanvas!
    var timer: Timer?
    let pauseButton = StudioButton(title: "Pause", target: nil, action: nil)
    let resetButton = StudioButton(title: "Replay", target: nil, action: nil)
    let scenarioPicker = NSPopUpButton(frame: .zero,pullsDown: false)
    var scenario: DemoScenario
    var pendingScenario: DemoScenario?
    var refinement = 6
    let viscositySlider = NSSlider(value: -3, minValue: -4, maxValue: -1, target: nil, action: nil)
    let viscosityLabel = text("Viscosity  0.001", size: 12, color: 0xD9E5EC)
    let counts = NSPopUpButton(frame: .zero, pullsDown: false)
    let renderMode = NSSegmentedControl(labels: ["Surface", "Particles"], trackingMode: .selectOne, target: nil, action: nil)
    let speed = NSSegmentedControl(labels: ["¼×", "½×", "1×"], trackingMode: .selectOne, target: nil, action: nil)
    let clockLabel = text("0.00 s", size: 13, weight: .medium, color: 0xD9E5EC)
    let detailLabel = text("", size: 11, color: 0x768A9B)
    let loop = NSButton(checkboxWithTitle: "Loop", target: nil, action: nil)
    let timeline = PlaybackTrack()
    var resetOptics = true
    let status = text("●  LIVE", size: 10, weight: .semibold, color: 0x78D8BC)
    var pointer: SIMD4<Float>?
    var pointerTime = 0.0
    var paused = false
    var busy = false
    var pendingReset = false
    var pendingScale: Int?
    var simulationSteps = 0
    var simulationTime = 0.0
    var playbackRate: Double { [0.25,0.5,1.0][max(0,speed.selectedSegment)] }
    var accumulator = 0.0
    var lastFrame = ProcessInfo.processInfo.systemUptime
    var fpsStart = ProcessInfo.processInfo.systemUptime
    var frameCount = 0
    var fps = 0
    var frameObserver: (() -> Void)?
    var frameCapture: ((MTLTexture, MTLCommandBuffer) -> Void)?

    init(_ gpu: Solver,scenario: DemoScenario = .damBreak) throws {
        self.gpu = gpu
        self.scenario = scenario
        scene = scenario.makeScene(gpu,scale: 6)
        let library = try gpu.device.makeLibrary(source: shaderSource("render"), options: nil)
        func pipeline(_ vertex: String, _ fragment: String, format: MTLPixelFormat = .bgra8Unorm,
                      additive: Bool = false, blending: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = format
            color.isBlendingEnabled = blending || additive
            color.sourceRGBBlendFactor = additive ? .one : .sourceAlpha
            color.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = additive ? .one : .oneMinusSourceAlpha
            return try gpu.device.makeRenderPipelineState(descriptor: descriptor)
        }
        background = try pipeline("tankVertex", "tankFragment")
        water = try pipeline("particleVertex", "particleFragment", blending: true)
        containerFrame = try pipeline("tankVertex", "containerFragment", blending: true)
        splats = try pipeline("particleVertex", "fieldFragment", format: .rgba16Float, additive: true)
        stir = try gpu.device.makeComputePipelineState(function: library.makeFunction(name: "stirParticles")!)
        smoothH = try gpu.device.makeComputePipelineState(function: library.makeFunction(name: "smoothHorizontal")!)
        smoothV = try gpu.device.makeComputePipelineState(function: library.makeFunction(name: "smoothVertical")!)
        opticalPipeline = try gpu.device.makeComputePipelineState(function: library.makeFunction(name: "waterOptics")!)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        makeMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 900),
            styleMask: [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Fluid Lab"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 960,height: 700)
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(hex: 0x0B121B)
        let root = window.contentView!
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(hex: 0x0B121B).cgColor
        let name = text("Fluid lab",size: 21,weight: .semibold,color: 0xE6EDF3)
        scenarioPicker.addItems(withTitles: DemoScenario.allCases.map { $0.title })
        scenarioPicker.selectItem(at: DemoScenario.allCases.firstIndex(of: scenario)!)
        scenarioPicker.font = .systemFont(ofSize: 12,weight: .medium)
        scenarioPicker.controlSize = .small
        scenarioPicker.isBordered = false
        scenarioPicker.target = self
        scenarioPicker.action = #selector(changeScenario)
        scenarioPicker.setAccessibilityLabel("Scenario")
        scenarioPicker.setAccessibilityIdentifier("scenarioPicker")
        scenarioPicker.widthAnchor.constraint(equalToConstant: 180).isActive = true
        for (index,value) in DemoScenario.allCases.enumerated() {
            scenarioPicker.item(at: index)?.toolTip = value.explanation
        }
        let experiment = NSStackView(views: [text("SCENE",size: 9,weight: .medium,color: 0x75899C),scenarioPicker])
        experiment.spacing = 8
        let identity = column([name,experiment],spacing: 7)
        clockLabel.font = .monospacedDigitSystemFont(ofSize: 13,weight: .medium)
        viscositySlider.target = self
        viscositySlider.action = #selector(changeViscosity)
        viscositySlider.isContinuous = true
        viscositySlider.setAccessibilityLabel("Viscosity")
        viscositySlider.widthAnchor.constraint(equalToConstant: 160).isActive = true
        let viscosityControl = column([viscosityLabel,viscositySlider],spacing: 3)
        let reading = NSStackView(views: [status,clockLabel])
        reading.spacing = 18
        let telemetry = column([reading,detailLabel],spacing: 8)
        telemetry.alignment = .trailing
        view = FluidCanvas(frame: .zero,device: gpu.device)
        view.colorPixelFormat = .bgra8Unorm
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = self
        view.pointerChanged = { [weak self] point,velocity in
            self?.pointer = point.map { SIMD4<Float>($0.x,$0.y,velocity.x,velocity.y) }
            self?.pointerTime = ProcessInfo.processInfo.systemUptime
        }
        pauseButton.primary = true
        pauseButton.hint = "␣"
        pauseButton.target = self; pauseButton.action = #selector(togglePause)
        pauseButton.setAccessibilityIdentifier("pauseResume")
        resetButton.target = self; resetButton.action = #selector(resetScene)
        resetButton.setAccessibilityIdentifier("resetSimulation")
        renderMode.selectedSegment = 0
        renderMode.target = self; renderMode.action = #selector(changeRenderMode)
        renderMode.setAccessibilityLabel("Render style")
        counts.addItems(withTitles: ["384 particles","864 particles","1,536 particles","3,456 particles"])
        counts.selectItem(at: 3)
        counts.isBordered = false
        counts.font = .monospacedDigitSystemFont(ofSize: 11,weight: .medium)
        counts.target = self; counts.action = #selector(changeCount)
        counts.setAccessibilityLabel("Particle count")
        speed.selectedSegment = 0
        speed.target = self; speed.action = #selector(changeSpeed)
        speed.setAccessibilityLabel("Playback speed")
        speed.toolTip = "Playback rate: ¼× is slow motion; 1× follows simulation time."
        loop.state = .on
        loop.font = .systemFont(ofSize: 11)
        loop.target = self; loop.action = #selector(changeLoop)
        let controls = NSStackView(views: [pauseButton,resetButton,renderMode,counts,speed,loop])
        controls.alignment = .centerY
        controls.spacing = 18
        let widths: [(NSView,CGFloat)] = [(pauseButton,110),(resetButton,86),(renderMode,148),(counts,142),(speed,118),(loop,60)]
        for (control,width) in widths { control.widthAnchor.constraint(equalToConstant: width).isActive = true }
        for button in [pauseButton,resetButton] {
            button.isBordered = false
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        let dock = studioPanel(0x121D29,radius: 12,border: 0x243443)
        controls.translatesAutoresizingMaskIntoConstraints = false
        dock.addSubview(controls)
        let instruction = text("DRAG TO STIR    ·    SPACE TO PAUSE    ·    ⌘R TO REPLAY",size: 9,weight: .medium,color: 0x61798E)
        for child in [identity,viscosityControl,telemetry,view!,timeline,dock,instruction] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }
        NSLayoutConstraint.activate([
            viscosityControl.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            viscosityControl.centerYAnchor.constraint(equalTo: identity.centerYAnchor),
            identity.topAnchor.constraint(equalTo: root.topAnchor,constant: 48),
            identity.leadingAnchor.constraint(equalTo: root.leadingAnchor,constant: 36),
            telemetry.topAnchor.constraint(equalTo: root.topAnchor,constant: 53),
            telemetry.trailingAnchor.constraint(equalTo: root.trailingAnchor,constant: -36),
            view.topAnchor.constraint(equalTo: identity.bottomAnchor,constant: 18),
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor,constant: 24),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor,constant: -24),
            view.bottomAnchor.constraint(equalTo: timeline.topAnchor,constant: -12),
            timeline.leadingAnchor.constraint(equalTo: root.leadingAnchor,constant: 48),
            timeline.trailingAnchor.constraint(equalTo: root.trailingAnchor,constant: -48),
            timeline.heightAnchor.constraint(equalToConstant: 2),
            timeline.bottomAnchor.constraint(equalTo: dock.topAnchor,constant: -20),
            dock.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            dock.widthAnchor.constraint(equalToConstant: 896),
            dock.heightAnchor.constraint(equalToConstant: 64),
            controls.centerXAnchor.constraint(equalTo: dock.centerXAnchor),
            controls.centerYAnchor.constraint(equalTo: dock.centerYAnchor),
            dock.bottomAnchor.constraint(equalTo: instruction.topAnchor,constant: -18),
            instruction.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            instruction.bottomAnchor.constraint(equalTo: root.bottomAnchor,constant: -24)
        ])
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        lastFrame = ProcessInfo.processInfo.systemUptime; fpsStart = lastFrame
        updateStats()
        let clock = Timer(timeInterval: 1.0/60,repeats: true) { [weak self] _ in self?.view.draw() }
        timer = clock
        RunLoop.main.add(clock,forMode: .common)
    }

    func makeMenu() {
        let bar = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Fluid Lab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(); appItem.submenu = appMenu; bar.addItem(appItem)
        let simulation = NSMenu(title: "Simulation")
        let pause = simulation.addItem(withTitle: "Pause / Resume", action: #selector(togglePause), keyEquivalent: " ")
        pause.keyEquivalentModifierMask = []; pause.target = self
        simulation.addItem(withTitle: "Replay", action: #selector(resetScene), keyEquivalent: "r").target = self
        simulation.addItem(.separator())
        for (index,value) in DemoScenario.allCases.enumerated() {
            let choice = simulation.addItem(withTitle: value.title,action: #selector(selectScenario(_:)),keyEquivalent: String(index+1))
            choice.tag = index
            choice.target = self
        }
        let item = NSMenuItem(title: "Simulation", action: nil, keyEquivalent: "")
        item.submenu = simulation; bar.addItem(item)
        NSApp.mainMenu = bar
    }

    @objc func togglePause() {
        paused.toggle(); accumulator = 0
        lastFrame = ProcessInfo.processInfo.systemUptime
        pauseButton.title = paused ? "Resume" : "Pause"
        pauseButton.needsDisplay = true
        updateStats()
    }
    @objc func resetScene() { pendingReset = true; pointer = nil }
    @objc func changeScenario() {
        let index = scenarioPicker.indexOfSelectedItem
        guard DemoScenario.allCases.indices.contains(index) else { return }
        pendingScenario = DemoScenario.allCases[index]
        pointer = nil
    }
    @objc func selectScenario(_ sender: NSMenuItem) {
        scenarioPicker.selectItem(at: sender.tag)
        changeScenario()
    }
    @objc func changeViscosity() {
        scene.viscosity = pow(10,viscositySlider.floatValue)
        viscosityLabel.stringValue = String(format: "Viscosity  %.4g", scene.viscosity)
    }
    @objc func changeCount() { pendingScale = [2,3,4,6][counts.indexOfSelectedItem] }
    @objc func changeRenderMode() { resetOptics = true }
    @objc func changeLoop() {}
    @objc func changeSpeed() {
        accumulator = 0
        lastFrame = ProcessInfo.processInfo.systemUptime
        updateStats()
    }

    func updateStats() {
        let time = simulationTime
        clockLabel.stringValue = String(format: "%.2f s",time)
        let count = NumberFormatter.localizedString(from: NSNumber(value: scene.initial.count),number: .decimal)
        detailLabel.stringValue = "\(count) particles  ·  \(fps) fps  ·  \(String(format: "%.2g×",playbackRate)) playback"
        status.stringValue = paused ? "●  PAUSED" : "●  LIVE"
        status.textColor = NSColor(hex: paused ? 0xD6BA80 : 0x78D8BC)
        timeline.fraction = CGFloat(min(time/6,1))
    }

    func draw(in view: MTKView) {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = min(now-lastFrame,0.05)
        lastFrame = now
        guard !busy, !window.isMiniaturized, view.drawableSize.width > 0, view.drawableSize.height > 0,
              let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let cmd = gpu.queue.makeCommandBuffer() else { return }
        var frameAdvance: Float = 0
        if !paused && loop.state == .on && simulationTime>=6 {
            pendingReset = true
        }
        if pendingScale != nil || pendingScenario != nil {
            refinement = pendingScale ?? refinement
            scenario = pendingScenario ?? scenario
            scene = scenario.makeScene(gpu,scale: refinement)
            changeViscosity()
            pendingScale = nil; pendingScenario = nil; pendingReset = true
            pointer = nil
            window.title = "Fluid Lab — \(scenario.title)"
        }
        if pendingReset {
            scene.reset()
            scene.gravity = scenario.acceleration(at: 0)
            simulationSteps = 0; simulationTime = 0; accumulator = 0; pendingReset = false; resetOptics = true
            updateStats()
        } else if !paused {
            do { try scene.prepareTimeStep() }
            catch { showError(error); return }
            accumulator = min(accumulator+elapsed*playbackRate,0.05)
            let steps = min(Int(accumulator/Double(scene.timeStep)),128)
            for step in 0..<steps {
                scene.gravity = scenario.acceleration(at: simulationTime+Double(step)*Double(scene.timeStep))
                if var input = pointer {
                    let decay = exp(-Float(now-pointerTime)*15)
                    input.z *= decay; input.w *= decay
                    let encoder = cmd.makeComputeCommandEncoder()!
                    encoder.setComputePipelineState(stir)
                    encoder.setBuffer(scene.particles, offset: 0, index: 0)
                    encoder.setBytes(&input, length: 16, index: 1)
                    var dt = scene.timeStep
                    encoder.setBytes(&dt,length: 4,index: 2)
                    encoder.dispatchThreads(MTLSize(width: scene.initial.count,height: 1,depth: 1),
                        threadsPerThreadgroup: MTLSize(width: stir.threadExecutionWidth,height: 1,depth: 1))
                    encoder.endEncoding()
                }
                scene.encodeStep(into: cmd)
            }
            accumulator -= Double(steps)*Double(scene.timeStep)
            simulationSteps += steps
            simulationTime += Double(steps)*Double(scene.timeStep)
            frameAdvance = Float(steps)*scene.timeStep
        }
        let width = Float(view.drawableSize.width), height = Float(view.drawableSize.height)
        let pixelsPerUnit = min((width-64)/1.6,height-48)
        var params = SIMD4<Float>(pixelsPerUnit*1.6/width,pixelsPerUnit/height,scene.spacing*2.2,Float(view.window?.backingScaleFactor ?? 1))
        self.view.projection = SIMD2<Float>(params.x,params.y)
        let fieldWidth = max(1,Int(width)/2), fieldHeight = max(1,Int(height)/2)
        if field?.width != fieldWidth || field?.height != fieldHeight {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                width: fieldWidth,height: fieldHeight,mipmapped: false)
            descriptor.usage = [.renderTarget,.shaderRead,.shaderWrite]; descriptor.storageMode = .private
            field = gpu.device.makeTexture(descriptor: descriptor)
            smoothed = gpu.device.makeTexture(descriptor: descriptor)
            optical = gpu.device.makeTexture(descriptor: descriptor)
            previousOptical = gpu.device.makeTexture(descriptor: descriptor)
            resetOptics = true
        }
        guard let field = field, let smoothed = smoothed, let optical = optical, let previousOptical = previousOptical else { showError(Failure("Could not allocate the fluid surface")); return }
        let surface = renderMode.selectedSegment == 0
        // Reconstruct a smooth density field on the GPU, then shade its contour.
        let fieldPass = MTLRenderPassDescriptor()
        fieldPass.colorAttachments[0].texture = field
        fieldPass.colorAttachments[0].loadAction = .clear
        fieldPass.colorAttachments[0].storeAction = .store
        fieldPass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        let densityEncoder = cmd.makeRenderCommandEncoder(descriptor: fieldPass)!
        if surface {
            densityEncoder.setRenderPipelineState(splats)
            densityEncoder.setVertexBuffer(scene.particles,offset: 0,index: 0)
            densityEncoder.setVertexBytes(&params,length: 16,index: 1)
            densityEncoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 6,instanceCount: scene.initial.count)
        }
        densityEncoder.endEncoding()
        if surface {
            var radius = max(1,pixelsPerUnit*scene.spacing*0.2)
            for (pipeline,input,output) in [(smoothH,field,smoothed),(smoothV,smoothed,field)] {
                let filter = cmd.makeComputeCommandEncoder()!
                filter.setComputePipelineState(pipeline)
                filter.setTexture(input,index: 0); filter.setTexture(output,index: 1)
                filter.setBytes(&radius,length: 4,index: 0)
                filter.dispatchThreads(MTLSize(width: fieldWidth,height: fieldHeight,depth: 1),
                    threadsPerThreadgroup: MTLSize(width: 16,height: 16,depth: 1))
                filter.endEncoding()
            }
        }
        var timing = SIMD4<Float>(frameAdvance,resetOptics ? 1 : 0,0,0)
        let opticsEncoder = cmd.makeComputeCommandEncoder()!
        opticsEncoder.setComputePipelineState(opticalPipeline)
        opticsEncoder.setTexture(field,index: 0)
        opticsEncoder.setTexture(previousOptical,index: 1)
        opticsEncoder.setTexture(optical,index: 2)
        opticsEncoder.setBytes(&params,length: 16,index: 0)
        opticsEncoder.setBytes(&timing,length: 16,index: 1)
        opticsEncoder.dispatchThreads(MTLSize(width: fieldWidth,height: 1,depth: 1),
            threadsPerThreadgroup: MTLSize(width: opticalPipeline.threadExecutionWidth,height: 1,depth: 1))
        opticsEncoder.endEncoding()
        resetOptics = false
        guard let encoder = cmd.makeRenderCommandEncoder(descriptor: pass) else {
            showError(Failure("Could not create the Metal renderer")); return
        }
        encoder.setRenderPipelineState(background)
        if !surface { params.z = -1 }
        encoder.setFragmentBytes(&params,length: 16,index: 0)
        encoder.setFragmentTexture(optical,index: 0)
        var cursor = pointer ?? SIMD4<Float>(-1,-1,0,0)
        encoder.setFragmentBytes(&cursor,length: 16,index: 1)
        encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 6)
        if !surface {
            params.z = scene.spacing*0.40
            encoder.setRenderPipelineState(water)
            encoder.setVertexBuffer(scene.particles,offset: 0,index: 0)
            encoder.setVertexBytes(&params,length: 16,index: 1)
            encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 6,instanceCount: scene.initial.count)
        }
        // The wall remains above both liquid and particle rendering.
        encoder.setRenderPipelineState(containerFrame)
        encoder.setFragmentBytes(&params,length: 16,index: 0)
        encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 6)
        encoder.endEncoding()
        swap(&self.optical,&self.previousOptical)
        frameCapture?(drawable.texture,cmd)
        cmd.present(drawable)
        busy = true
        cmd.addCompletedHandler { [weak self] completed in
            let error = completed.error
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                if let error = error { self.showError(error) }
                else { self.frameObserver?() }
            }
        }
        cmd.commit()
        frameCount += 1
        if now-fpsStart >= 0.25 {
            fps = Int((Double(frameCount)/(now-fpsStart)).rounded())
            frameCount = 0; fpsStart = now; updateStats()
        }
    }

    func showError(_ error: Error) {
        timer?.invalidate()
        let alert = NSAlert(); alert.messageText = "The simulation stopped"
        alert.informativeText = String(describing: error); alert.runModal(); NSApp.terminate(nil)
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate() }
}

func runDemo(_ gpu: Solver, smokeTest: Bool = false, previewSteps: Int? = nil, scenario: DemoScenario = .damBreak, previewDestination: URL? = nil) throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let controller = try DemoController(gpu,scenario: scenario)
    let smoke = (smokeTest || previewSteps != nil) ? DemoSmokeTest(controller, previewSteps: previewSteps,destination: previewDestination) : nil
    app.delegate = controller
    withExtendedLifetime((controller,smoke)) { app.run() }
}
