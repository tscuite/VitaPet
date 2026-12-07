import AppKit
import SceneKit
import simd

public enum PointerCompanionAction: Equatable, Sendable {
    case move
    case leftClick
    case rightClick
    case wheelClick
    case scroll(up: Bool)
    /// Trackpad two-finger flick at the start of a horizontal gesture.
    case swipe(rightward: Bool)
}

@MainActor
final class SiameseMouse {
    private let home: SIMD3<Float> = [-1.12, 0, 0.07]
    let node: SCNNode
    private let left: SCNNode
    private let right: SCNNode
    private let wheel: SCNNode
    private let tire = SCNMaterial()
    private let tread = SCNMaterial()
    private let treadRest: NSColor
    private let treadLit: NSColor
    private var lastPosition: SIMD2<Float>?
    private var target: SIMD3<Float> = .zero
    private var lastFrame: TimeInterval = 0
    private var activeUntil: TimeInterval = 0
    private var leftUntil: TimeInterval = 0
    private var rightUntil: TimeInterval = 0
    private var wheelUntil: TimeInterval = 0
    private var wheelTarget: Float = 0
    private var wheelAngle: Float = 0
    private var wheelLit = false
    private(set) var grip: Float = 0

    var isAnimating: Bool { activeUntil != 0 }

    var pawTarget: SIMD3<Float> {
        let position: SIMD3<Float>
        if wheelLit {
            position = [0, 0.120, 0.02]
        } else if !left.isHidden && leftUntil >= rightUntil {
            position = [-0.071, 0.105, 0.08]
        } else if !right.isHidden {
            position = [0.071, 0.105, 0.08]
        } else {
            position = [0, 0.105, -0.04]
        }
        return node.simdConvertPosition(position, to: nil)
    }

    init?(in root: SCNNode, style: DeskStyle = .cream) {
        guard let node = root.childNode(withName: "mouse", recursively: false),
              let left = node.childNode(withName: "mouse-left", recursively: false),
              let right = node.childNode(withName: "mouse-right", recursively: false),
              let wheel = node.childNode(withName: "mouse-wheel", recursively: false) else { return nil }
        self.node = node
        self.left = left
        self.right = right
        self.wheel = wheel
        node.simdPosition = home
        node.simdEulerAngles.y = -0.10

        let palette = style.mouse
        for (name, hex) in [("mouse-skirt", palette.skirt), ("mouse-dome", palette.dome), ("mouse-seams", palette.seams)] {
            node.childNode(withName: name, recursively: false)?.geometry?.firstMaterial?.diffuse.contents = deskColor(hex)
        }
        self.treadRest = style.tread
        self.treadLit = style.lit

        let bounds = wheel.boundingBox
        wheel.position = SCNVector3(
            (bounds.min.x + bounds.max.x) / 2,
            (bounds.min.y + bounds.max.y) / 2,
            (bounds.min.z + bounds.max.z) / 2
        )
        wheel.geometry = nil
        let cylinder = SCNCylinder(radius: 0.027, height: 0.035)
        tire.diffuse.contents = deskColor(palette.tire)
        cylinder.firstMaterial = tire
        let rotor = SCNNode(geometry: cylinder)
        rotor.simdEulerAngles.z = .pi / 2
        wheel.addChildNode(rotor)

        tread.lightingModel = .constant
        tread.diffuse.contents = treadRest
        let ridge = SCNBox(width: 0.029, height: 0.0022, length: 0.0030, chamferRadius: 0.0005)
        ridge.firstMaterial = tread
        for step in 0..<8 {
            let angle = Float(step) * .pi / 4
            let mark = SCNNode(geometry: ridge)
            mark.simdPosition = [0, 0.027 * cos(angle), 0.027 * sin(angle)]
            mark.simdEulerAngles.x = angle
            wheel.addChildNode(mark)
        }
        reset()
    }

    func react(at position: CGPoint, to action: PointerCompanionAction, time: TimeInterval) {
        guard position.x.isFinite, position.y.isFinite else { return }
        let point = SIMD2(Float(min(1, max(0, position.x))), Float(min(1, max(0, position.y))))
        if action == .move, let lastPosition, simd_distance_squared(point, lastPosition) < 0.0028 * 0.0028 {
            return
        }
        lastPosition = point
        target = home + [(point.x - 0.5) * 0.26, 0, (point.y - 0.5) * 0.29]
        if !isAnimating { lastFrame = time }
        activeUntil = time + 0.68

        switch action {
        case .leftClick: leftUntil = time + 0.21
        case .rightClick: rightUntil = time + 0.21
        case .wheelClick: wheelUntil = time + 0.25
        case .scroll(let up):
            wheelUntil = time + 0.25
            wheelTarget = wheelAngle + (up ? -1 : 1) * .pi / 2
        case .move, .swipe: break  // Swipes lean the cat, not the mouse.
        }
    }

    func advance(to time: TimeInterval) {
        guard isAnimating else { return }
        let delta = min(0.05, max(0, time - lastFrame))
        lastFrame = time
        let engaged = time < activeUntil
        let p = Float(1 - exp(-delta * 23))
        grip += ((engaged ? 1 : 0) - grip) * p
        let aim = engaged ? target : home
        node.simdPosition += (aim - node.simdPosition) * p
        if !engaged, grip < 0.003, simd_distance_squared(node.simdPosition, home) < 0.000001 {
            reset()
            return
        }

        left.isHidden = time >= leftUntil
        right.isHidden = time >= rightUntil
        let wheelActive = time < wheelUntil
        let depth: Float = (!left.isHidden || !right.isHidden || wheelActive) ? 0.10 : 0
        node.simdScale.y += (1.22 * (1 - depth) - node.simdScale.y) * p
        setWheelLit(wheelActive)
        wheelAngle += (wheelTarget - wheelAngle) * p
        wheel.simdEulerAngles.x = wheelAngle
    }

    func reset() {
        activeUntil = 0
        lastPosition = nil
        leftUntil = 0
        rightUntil = 0
        wheelUntil = 0
        grip = 0
        node.simdPosition = home
        node.simdScale = .init(repeating: 1.22)
        left.isHidden = true
        right.isHidden = true
        setWheelLit(false)
        // Keep the wheel's last angle; stopping a scroll shouldn't rewind it.
        wheelAngle.formTruncatingRemainder(dividingBy: 2 * .pi)
        wheelTarget = wheelAngle
    }

    private func setWheelLit(_ lit: Bool) {
        guard wheelLit != lit else { return }
        wheelLit = lit
        tire.emission.contents = lit ? treadLit : NSColor.black
        tread.diffuse.contents = lit ? treadLit : treadRest
    }
}
