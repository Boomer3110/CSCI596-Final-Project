import Foundation
import Metal

// Initial conditions and external forcing. All scenarios share the SPH solver.
enum DemoScenario: String, CaseIterable {
    case damBreak = "dam-break"
    case waveCollision = "wave-collision"
    case poolSplash = "pool-splash"
    case sloshing = "sloshing"

    var title: String {
        switch self {
        case .damBreak: return "Dam break"
        case .waveCollision: return "Wave collision"
        case .poolSplash: return "Pool splash"
        case .sloshing: return "Sloshing tank"
        }
    }
    var explanation: String {
        switch self {
        case .damBreak: return "Release a tall water column into the tank."
        case .waveCollision: return "Two equal columns collapse toward each other."
        case .poolSplash: return "A falling body of water splashes into a shallow pool."
        case .sloshing: return "A gentle side-to-side sway keeps the water moving."
        }
    }

    func spacing(scale: Int) -> Float {
        switch self {
        case .damBreak, .waveCollision: return 0.07/Float(scale)
        case .poolSplash, .sloshing: return 1.6/Float(24*scale)
        }
    }

    func particles(scale: Int) -> [SIMD4<Float>] {
        precondition((1...6).contains(scale))
        let s = spacing(scale: scale)
        var points = [SIMD4<Float>]()
        func append(_ x: Float,_ y: Float) { points.append(SIMD4(x,y,0,0)) }
        switch self {
        case .damBreak:
            for y in 0..<12*scale { for x in 0..<8*scale {
                append((Float(x)+0.5)*s,(Float(y)+0.5)*s)
            } }
        case .waveCollision:
            for y in 0..<12*scale { for x in 0..<4*scale {
                let px = (Float(x)+0.5)*s, py = (Float(y)+0.5)*s
                append(px,py)
                append(1.6-px,py)
            } }
        case .poolSplash, .sloshing:
            let rows = (self == .poolSplash ? 3 : 4)*scale
            for y in 0..<rows { for x in 0..<24*scale {
                append((Float(x)+0.5)*s,(Float(y)+0.5)*s)
            } }
            if self == .poolSplash {
                // Four-way symmetry gives an exact, resolution-independent
                // particle count without overlapping the pool or the walls.
                let quarterCount = 6*scale*scale
                let side = Int(ceil(sqrt(Double(quarterCount)*4/Double.pi)))+1
                var quarter = [(x: Int,y: Int,distance: Int)]()
                for y in 0..<side { for x in 0..<side {
                    quarter.append((x,y,(2*x+1)*(2*x+1)+(2*y+1)*(2*y+1)))
                } }
                quarter.sort {
                    if $0.distance != $1.distance { return $0.distance<$1.distance }
                    if $0.y != $1.y { return $0.y<$1.y }
                    return $0.x<$1.x
                }
                for cell in quarter.prefix(quarterCount) {
                    let dx = (Float(cell.x)+0.5)*s, dy = (Float(cell.y)+0.5)*s
                    for sy: Float in [-1,1] { for sx: Float in [-1,1] {
                        append(0.8+sx*dx,0.72+sy*dy)
                    } }
                }
            }
        }
        return points
    }

    func acceleration(at time: Double) -> SIMD2<Float> {
        guard self == .sloshing else { return SIMD2(0,-9.81) }
        let t = max(0,time)
        let ramp = 1-exp(-3*t)
        let horizontal = 1.6*ramp*sin(2*Double.pi*t/2.4)
        return SIMD2(Float(horizontal),-9.81)
    }

    func makeScene(_ gpu: Solver,scale: Int) -> Scene {
        let scene = Scene(gpu,scale: scale,particles: particles(scale: scale),spacing: spacing(scale: scale))
        scene.gravity = acceleration(at: 0)
        return scene
    }
}
