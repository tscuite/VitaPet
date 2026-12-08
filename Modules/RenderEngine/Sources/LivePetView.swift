import AppKit
import Metal
import SceneKit
import simd

/// KuroCat ships cream caps and a white mouse; KimiCat swaps in a pink board and a black mouse.
enum DeskStyle {
    case cream
    case pink

    var board: UInt32 { self == .pink ? 0x5B0F33 : 0x655850 }
    var cap: UInt32 { self == .pink ? 0xEE5C93 : 0xDCC4AB }
    var ink: NSColor {
        self == .pink
            ? NSColor(srgbRed: 1, green: 0.97, blue: 0.98, alpha: 1)
            : NSColor(srgbRed: 0.22, green: 0.14, blue: 0.11, alpha: 1)
    }
    var pressed: (fill: UInt32, glow: UInt32) {
        self == .pink ? (0xFFC2DA, 0xE0135F) : (0xFF9540, 0xBC530B)
    }
    var mouse: (dome: UInt32, skirt: UInt32, seams: UInt32, tire: UInt32) {
        self == .pink ? (0x2E2E33, 0x1B1B1F, 0x3C3C43, 0x3A3A41) : (0xFFFFFF, 0xB7B5AC, 0x8E9099, 0x40404A)
    }
    var tread: NSColor { self == .pink ? NSColor(white: 0.74, alpha: 1) : .lightGray }
    var lit: NSColor { self == .pink ? .systemPink : .systemOrange }
    /// KuroCat accents W/A/S/D and Return; the 2D art paints them orange, KimiCat's mint.
    var accent: UInt32 { self == .pink ? 0xA9E88C : 0xFF9540 }
    var accentInk: NSColor { self == .pink ? NSColor(white: 0.16, alpha: 1) : NSColor(srgbRed: 1, green: 0.97, blue: 0.95, alpha: 1) }
}

/// KuroCat ships a 65% compact board and a full-size ANSI one, either facing the cat or the viewer.
enum KeyboardLayout {
    case full
    case compact

    var rows: Double { self == .compact ? 5 : 6 }
}

enum CollarColor: String {
    case none, red, blue, pink, green

    /// KuroCat's 3D collar palette.
    var hex: UInt32? {
        switch self {
        case .none: nil
        case .red: 0xD9483B
        case .blue: 0x3D7CC9
        case .pink: 0xE57B98
        case .green: 0x4FA368
        }
    }
}

/// Everything the desk and the cat's accessories are drawn from.
struct DeskConfig {
    var style: DeskStyle = .cream
    var layout: KeyboardLayout = .full
    /// KuroCat's "facing the cat": the space bar sits at the cat's paws, esc at the viewer's end.
    var facesCat = true
    var headset = false
    var collar: CollarColor = .none

    static let kimiCat = DeskConfig(style: .pink, layout: .compact, facesCat: true, headset: true, collar: .none)
}

func deskColor(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

@MainActor
final class LivePetView: SCNView {
    private static let keyHeight: Float = 0.060
    private static let keyRestY: Float = 0.118
    private static let keyTravel: Float = 0.040
    private static let reachEnd = 0.075
    private static let holdEnd = 0.168
    private static let releaseEnd = 0.260
    private static let restEnd = 0.320

    private struct Paw {
        let hand: SCNNode
        let arm: SCNNode
        let home: SIMD3<Float>
        let shoulder: SIMD3<Float>
        let side: Float
        var strike: Strike?
    }

    private struct Strike {
        let cap: SCNNode
        let from: SIMD3<Float>
        let at: TimeInterval
    }

    /// KuroCat's floating key bubble: the pressed cap's legend pops up and drifts away, fading
    /// once the key is released.
    private struct Bubble {
        let node: SCNNode
        let key: UInt16
        let baseY: Float
        let at: TimeInterval
        var upAt: TimeInterval?
    }

    private let model: SCNNode
    private let tailHinge: SCNNode?
    private var tailWag: (startedAt: TimeInterval, repeating: Bool)?
    private let mouse: SiameseMouse?
    private let pawClearance: Float
    private let keyboardNodes: [SCNNode]
    private let legends: [UInt16: String]
    private var bubbles: [Bubble] = []
    private(set) var followsSpriteMotion = false
    /// Mirror special actions around the model's centre and the camera's axis.
    private let pivot: SIMD3<Float>
    private let viewAxis: SIMD3<Float>
    /// KuroCat's scruff lift: the pointer holds the back of the neck, the cat hangs from it and swings.
    private struct Spring {
        var x: Float = 0
        var v: Float = 0
        let hz: Float
        let damping: Float

        /// KuroCat's Spring1D: 240 Hz substeps of a damped spring.
        mutating func step(target: Float, dt: Float) {
            let w = 2 * Float.pi * hz
            var remaining = dt
            while remaining > 0 {
                let h = min(remaining, 1 / 240)
                v += (w * w * (target - x) - 2 * damping * w * v) * h
                x += v * h
                remaining -= h
            }
        }

        mutating func kick(_ impulse: Float) { v += impulse }
    }

    private static let scruffDeform = """
    #pragma arguments
    float scruff;
    #pragma body
    float belly = 1.0 - smoothstep(0.65, 1.30, _geometry.position.y);
    float swell = 1.0 - 0.16 * scruff * belly * smoothstep(0.0, 0.25, _geometry.position.y);
    _geometry.position.x *= swell;
    _geometry.position.z *= swell;
    """

    private var scruffed = false
    /// The pointer is down on the cat: until it is released, nothing takes the cat back to its desk.
    private(set) var isHeld = false
    /// The cat was dropped away from its desk: it sits without the keyboard until it comes home.
    private(set) var isAwayFromDesk = false
    private var scruffAmount = Spring(hz: 5.0, damping: 0.72)
    private var scruffSwing = Spring(hz: 3.4, damping: 0.45)
    private var scruffDragVelX: Float = 0
    private var scruffStart: TimeInterval = 0
    private var lastAdvanceAt: TimeInterval?
    private var spriteMotion = (xScale: Float(1), yScale: Float(1), rotation: Float(0), dx: Float(0), dy: Float(0))
    /// Back of the neck: KuroCat swings the whole cat from here.
    private let nape: SIMD3<Float>
    /// Hind paws re-origined at their own centre, so they can drop and tilt like KuroCat's.
    private let hindPaws: [(holder: SCNNode, home: SIMD3<Float>)]
    /// Legs that only show while the cat hangs, from the hip to the dangling foot.
    private var legs: [(node: SCNNode, hip: SIMD3<Float>)] = []
    private let bodyMaterials: [SCNMaterial]

    var supportsPointer: Bool { mouse != nil }
    var hasDesk: Bool { !caps.isEmpty }
    /// The desk alone, so the host can park it on screen while the cat walks off.
    var onLeaveDesk: (@MainActor (NSImage) -> Void)?
    var onReturnDesk: (@MainActor () -> Void)?
    private let capMaterial: SCNMaterial
    private let pressedMaterial: SCNMaterial
    /// Accented caps keep their own rest material so a press still flashes the pressed colour.
    private let restMaterial: [ObjectIdentifier: SCNMaterial]
    private static let accentCodes: Set<UInt16> = [13, 0, 1, 2, 36]  // W A S D Return
    private let caps: [UInt16: SCNNode]
    private var strikes: [UInt16: TimeInterval] = [:]
    private var paws: [Paw] = []
    private var ticker: Timer?
    private var sleeping = false
    private var coveringEyes = false
    private var purr: (at: TimeInterval, fromScale: SIMD3<Float>)?
    private var lean: (at: TimeInterval, rightward: Bool)?
    /// Idle life for the stand-alone model (no desk): layer-composited breathing plus an
    /// occasional blink or head turn, so SceneKit only renders for those short gestures.
    private let headGroup: SCNNode?
    private var gestureTimer: Timer?
    private var blinking = false
    private static let headActionKey = "liveliness.head"
    private static var bubbleImages: [String: (NSImage, Float)] = [:]

    init?(modelURL: URL, hasDesk: Bool, modelName: String, desk: DeskConfig = DeskConfig()) {
        guard MTLCreateSystemDefaultDevice() != nil,
              let scene = try? SCNScene(url: modelURL),
              let model = scene.rootNode.childNode(withName: modelName, recursively: false)
        else { return nil }
        let mitt = hasDesk ? scene.rootNode.childNode(withName: "mitt", recursively: false) : nil
        guard !hasDesk || mitt != nil else { return nil }

        self.model = model
        tailHinge = hasDesk ? Self.makeTailHinge(in: model) : nil
        capMaterial = LivePetView.material(desk.style.cap)
        pressedMaterial = LivePetView.material(desk.style.pressed.fill, glow: desk.style.pressed.glow)
        let accent = LivePetView.material(desk.style.accent)
        headGroup = model.childNode(withName: "headGroup", recursively: false)
        mouse = hasDesk ? SiameseMouse(in: scene.rootNode, style: desk.style) : nil
        pawClearance = mitt.map { -Float($0.boundingBox.min.y) * 0.125 } ?? 0
        let box = model.boundingBox
        pivot = [Float(box.min.x + box.max.x) / 2, Float(box.min.y + box.max.y) / 2, Float(box.min.z + box.max.z) / 2]
        nape = [pivot.x, 1.32, pivot.z]
        hindPaws = ["hind0", "hind1"].compactMap { name in
            guard let node = model.childNode(withName: name, recursively: false) else { return nil }
            let bounds = node.boundingBox
            let home = SIMD3<Float>(Float(bounds.min.x + bounds.max.x) / 2, Float(bounds.min.y + bounds.max.y) / 2,
                                    Float(bounds.min.z + bounds.max.z) / 2)
            let holder = SCNNode()
            holder.simdPosition = home
            model.addChildNode(holder)
            holder.addChildNode(node)
            node.simdPosition = -home
            return (holder, home)
        }
        bodyMaterials = model.childNode(withName: "body", recursively: false)?.geometry?.materials ?? []
        for material in bodyMaterials { material.shaderModifiers = [.geometry: Self.scruffDeform] }
        let cameraNode: SCNNode
        if hasDesk {
            let aim: Float = mouse == nil ? 0.045 : -0.06
            let camera = SCNCamera()
            camera.usesOrthographicProjection = true
            camera.orthographicScale = mouse == nil ? 1.54 : 1.63
            cameraNode = SCNNode()
            cameraNode.camera = camera
            cameraNode.simdPosition = [aim + 0.375, 4.55, 6.0]
            cameraNode.look(at: SCNVector3(CGFloat(aim), 0.88, 0.64))
            scene.rootNode.addChildNode(cameraNode)
            let keyboard = Self.makeKeyboard(in: scene.rootNode, desk: desk, accent: accent)
            keyboardNodes = [keyboard.board] + keyboard.keys
            legends = keyboard.legends
            caps = keyboard.caps
            restMaterial = keyboard.caps.reduce(into: [:]) { result, entry in
                if Self.accentCodes.contains(entry.key) { result[ObjectIdentifier(entry.value)] = accent }
            }
        } else {
            guard let camera = scene.rootNode.childNode(withName: "camera", recursively: false),
                  camera.camera != nil else { return nil }
            cameraNode = camera
            keyboardNodes = []
            legends = [:]
            caps = [:]
            restMaterial = [:]
        }
        viewAxis = cameraNode.simdWorldFront
        super.init(frame: .zero, options: nil)

        self.scene = scene
        scene.background.contents = NSColor.clear
        backgroundColor = .clear
        autoresizingMask = [.width, .height]
        antialiasingMode = .multisampling4X
        preferredFramesPerSecond = hasDesk ? 60 : 30
        pointOfView = cameraNode
        if !hasDesk, headGroup != nil { startLiveliness() }

        if desk.headset { Self.addHeadset(to: model) }
        if let collar = desk.collar.hex { Self.addCollar(to: model, color: collar) }

        guard let mitt else { return }
        addLight(.ambient, 405)
        addLight(.directional, 640, angles: [-0.72, -0.40, 0])
        addLight(.directional, 255, angles: [-0.49, 0.82, 0])

        mitt.removeFromParentNode()
        let limb = SCNSphere(radius: 1)
        limb.segmentCount = 16
        limb.firstMaterial = Self.material(0x604737)
        for side: Float in [-1, 1] {
            let hand = mitt.clone()
            hand.name = side < 0 ? "paw-left" : "paw-right"
            hand.simdScale = [0.104, 0.125, 0.113]
            let arm = SCNNode(geometry: limb)
            scene.rootNode.addChildNode(arm)
            scene.rootNode.addChildNode(hand)
            let paw = Paw(hand: hand, arm: arm, home: [side * 0.246, 0.19, 0.52],
                          shoulder: [side * 0.46, 0.527, 0.312], side: side)
            paws.append(paw)
            position(paw, at: paw.home)
        }
        for paw in hindPaws {
            let leg = SCNNode(geometry: limb)
            leg.isHidden = true
            model.addChildNode(leg)
            legs.append((leg, [paw.home.x * 0.74, 0.16, paw.home.z]))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    isolated deinit {
        ticker?.invalidate()
        gestureTimer?.invalidate()
    }

    func setSleeping(_ sleeping: Bool) {
        guard self.sleeping != sleeping else { return }
        self.sleeping = sleeping
        if sleeping {
            stopTyping()
            stopPointer()
            blinking = false
        }
        model.simdScale.y = sleeping ? 0.87 : 1
        applyEyelids()
    }

    /// KuroCat closes the eyes while the user types a password (Secure Input). Sleep lids win;
    /// waking from sleep re-applies the cover if secure input is still active.
    func setCoveringEyes(_ covering: Bool) {
        guard hasDesk, coveringEyes != covering else { return }
        coveringEyes = covering
        applyEyelids()
    }

    private func applyEyelids() {
        let closed = sleeping || coveringEyes || blinking
        for index in 0...1 {
            model.childNode(withName: "eye\(index)", recursively: true)?.isHidden = closed
            model.childNode(withName: "lid\(index)", recursively: true)?.isHidden = !closed
        }
    }

    /// Returns whether a new strike started, so callers can fire the click sound once
    /// instead of once per autorepeat.
    @discardableResult
    func press(_ keyCode: UInt16) -> Bool {
        guard !isHidden, !sleeping, !followsSpriteMotion, !isAwayFromDesk, let cap = caps[keyCode] else { return false }
        let now = CACurrentMediaTime()
        advance(at: now)
        // Coalesce autorepeat on a cap that is already moving so it can finish the strike.
        guard strikes[keyCode] == nil else { return false }
        strikes[keyCode] = now

        let near = cap.simdPosition.x < 0 && (mouse?.grip ?? 0) < 0.35 ? 0 : 1
        let far = 1 - near
        let nearBusy = paws[near].strike.map { now - $0.at < Self.holdEnd } ?? false
        let farBusy = paws[far].strike.map { now - $0.at < Self.holdEnd } ?? false
        let index = nearBusy && !farBusy ? far : near
        paws[index].strike = Strike(cap: cap, from: paws[index].hand.simdPosition, at: now)
        if let legend = legends[keyCode] { spawnBubble(legend, key: keyCode, above: cap, at: now) }
        startTicker()
        return true
    }

    /// Key release: KuroCat fades the bubble out 180–550 ms after the key comes up.
    func release(_ keyCode: UInt16) {
        for index in bubbles.indices where bubbles[index].key == keyCode && bubbles[index].upAt == nil {
            bubbles[index].upAt = CACurrentMediaTime()
        }
        if bubbles.contains(where: { $0.upAt != nil }) { startTicker() }
    }

    func reactToPointer(at position: CGPoint, action: PointerCompanionAction) {
        guard hasDesk, !isHidden, !sleeping, !followsSpriteMotion, !isAwayFromDesk else { return }
        if case .swipe(let rightward) = action {
            lean = (CACurrentMediaTime(), rightward)
            startTicker()
            return
        }
        guard let mouse else { return }
        mouse.react(at: position, to: action, time: CACurrentMediaTime())
        if mouse.isAnimating { startTicker() }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance(at: CACurrentMediaTime()) }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    /// Head region of the pet window: KuroCat's head/body hit spots let a pat purr instead of
    /// a generic reaction. Returns whether the tap landed on the head.
    func patHeadIfHit(at point: CGPoint, in size: CGSize) -> Bool {
        guard hasDesk, !isHidden, !sleeping, purr == nil, size.height > 0, point.y >= size.height * 0.52 else {
            return false
        }
        purr = (CACurrentMediaTime(), model.simdScale)
        startTicker()
        return true
    }

    private static func makeTailHinge(in model: SCNNode) -> SCNNode? {
        guard let tail = model.childNode(withName: "tail", recursively: false) else { return nil }
        let pieces = model.childNodes.filter { $0 === tail || $0.name?.hasPrefix("tail-tip") == true }
        let hinge = SCNNode()
        hinge.name = "tail-hinge"
        // The bundled rig bakes the tail meshes at the cat's origin; hinge them at the root of the tail.
        let bounds = tail.boundingBox
        hinge.simdPosition = [Float(bounds.min.x) + 0.02, 0.20, Float(bounds.min.z + bounds.max.z) / 2]
        model.addChildNode(hinge)
        for piece in pieces {
            let offset = piece.simdPosition - hinge.simdPosition
            hinge.addChildNode(piece)
            piece.simdPosition = offset
        }
        return hinge
    }

    func wagTail(repeating: Bool = false) -> Bool {
        guard tailHinge != nil, !isHidden else { return false }
        if tailWag?.repeating == true { return true }
        tailWag = (CACurrentMediaTime(), repeating)
        startTicker()
        return true
    }

    func stopTailWag(repeatingOnly: Bool = false) {
        guard let tailWag, !repeatingOnly || tailWag.repeating else { return }
        self.tailWag = nil
        tailHinge?.simdEulerAngles = .zero
        stopTickerIfIdle()
    }

    /// Special actions move the model alone, even when the pet normally sits at a desk.
    func beginSpriteMotion() {
        // Already off the desk: nothing to park again, so a second action cannot move the parked copy.
        guard !followsSpriteMotion else { return }
        followsSpriteMotion = true
        stopTyping()
        stopPointer()
        purr = nil
        lean = nil
        if hasDesk, !isAwayFromDesk, !isHidden, window != nil, let desk = deskSnapshot() { onLeaveDesk?(desk) }
        for node in deskNodes { node.isHidden = true }
        stopTickerIfIdle()
    }

    /// The desk exactly as it renders now, without the cat or its paws, so the parked copy matches.
    private func deskSnapshot() -> NSImage? {
        model.isHidden = true
        for paw in paws {
            paw.hand.isHidden = true
            paw.arm.isHidden = true
        }
        defer {
            model.isHidden = false
            for paw in paws {
                paw.hand.isHidden = false
                paw.arm.isHidden = false
            }
        }
        return snapshot()
    }

    func resetPose() {
        setScruffed(false)
        if followsSpriteMotion, !isAwayFromDesk { onReturnDesk?() }
        followsSpriteMotion = false
        for node in deskNodes where !isAwayFromDesk { node.isHidden = false }
        applySpriteMotion(xScale: 1, yScale: 1, rotation: 0, dx: 0, dy: 0)
        model.simdScale.y = sleeping ? 0.87 : 1
        headGroup?.removeAction(forKey: Self.headActionKey)
        headGroup?.simdEulerAngles = .zero
    }

    /// Breathing runs on the view layer, composited by the window server without SceneKit frames.
    /// Every few seconds a gesture blinks and, half the time, turns the head via a short SCNAction.
    private func startLiveliness() {
        let breath = CABasicAnimation(keyPath: "transform.scale.y")
        breath.fromValue = 1
        breath.toValue = 1.014
        breath.duration = 1.8
        breath.autoreverses = true
        breath.repeatCount = .infinity
        breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(breath, forKey: "liveliness.breath")
        scheduleGesture(after: 1.5)
    }

    private func scheduleGesture(after delay: Double? = nil) {
        gestureTimer?.invalidate()
        let timer = Timer(timeInterval: delay ?? Double.random(in: 2.4...5.5), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.gesture() }
        }
        RunLoop.main.add(timer, forMode: .common)
        gestureTimer = timer
    }

    private func gesture() {
        if !isHidden, !sleeping, !followsSpriteMotion {
            blinking = true
            applyEyelids()
            if Bool.random(), let headGroup {
                headGroup.runAction(SCNAction.rotateTo(x: 0, y: CGFloat(Float.random(in: -0.14...0.14)),
                                                       z: CGFloat(Float.random(in: -0.10...0.10)),
                                                       duration: 0.6, usesShortestUnitArc: true),
                                    forKey: Self.headActionKey)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.blinking = false
                    self.applyEyelids()
                }
            }
        }
        scheduleGesture()
    }

    /// The cat stays where it was dropped, without its keyboard; the desk waits where it was left.
    func setAwayFromDesk(_ away: Bool) {
        guard away != isAwayFromDesk else { return }
        isAwayFromDesk = away
        if !away, !followsSpriteMotion {
            onReturnDesk?()
            for node in deskNodes { node.isHidden = false }
        }
    }

    func setHeld(_ held: Bool) {
        isHeld = held
    }

    /// KuroCat's scruff lift: while the pointer drags the pet, the cat hangs from the back of
    /// its neck. Only while the desk is parked (a sprite-driven action).
    func setScruffed(_ active: Bool) {
        guard active != scruffed, !active || isHeld else { return }
        scruffed = active
        if !active { isHeld = false }
        scruffAmount = Spring(hz: 5.0, damping: 0.72)
        scruffSwing = Spring(hz: 3.4, damping: 0.45)
        scruffDragVelX = 0
        if active {
            scruffStart = CACurrentMediaTime()
            scruffAmount.kick(2.4)
            scruffSwing.kick(Bool.random() ? 1.9 : -1.9)
        }
        let parked = !active && followsSpriteMotion
        for index in paws.indices {
            paws[index].hand.isHidden = parked
            paws[index].arm.isHidden = parked
            paws[index].hand.simdScale = [0.104, 0.125, 0.113]
            if !active { position(paws[index], at: index == 0 ? leftPawRest() : paws[index].home) }
        }
        for index in hindPaws.indices {
            hindPaws[index].holder.simdPosition = hindPaws[index].home
            hindPaws[index].holder.simdEulerAngles = .zero
            hindPaws[index].holder.simdScale = [1, 1, 1]
            legs[index].node.isHidden = true
        }
        if !active, tailWag == nil { tailHinge?.simdEulerAngles = .zero }
        applySpriteMotion(xScale: spriteMotion.xScale, yScale: spriteMotion.yScale,
                          rotation: spriteMotion.rotation, dx: spriteMotion.dx, dy: spriteMotion.dy)
        if active { startTicker() } else { stopTickerIfIdle() }
    }

    /// The held cat trails behind the pointer; a stopped pointer lets it swing back.
    func scruffDrag(velocity: CGPoint) {
        guard scruffed else { return }
        let unit = bounds.height > 0 ? Float(2 * (pointOfView?.camera?.orthographicScale ?? 1.6) / bounds.height) : 0
        let vx = min(2.8, max(-2.8, Float(velocity.x) * unit))
        scruffDragVelX = scruffDragVelX * 0.4 + vx * 0.6
        scruffSwing.kick(-vx * 2.1)
    }

    /// A negative sprite x-scale reads as the model turning aside rather than flipping.
    func applySpriteMotion(xScale: Float, yScale: Float, rotation: Float, dx: Float, dy: Float) {
        spriteMotion = (xScale, yScale, rotation, dx, dy)
        let turn = (1 - min(1, max(-1, xScale))) * 0.3
        let spin = simd_quatf(angle: rotation, axis: viewAxis) * simd_quatf(angle: turn, axis: [0, 1, 0])
        let scale = SIMD3<Float>(abs(xScale), yScale, 1)
        let unit = bounds.height > 0 ? Float(2 * (pointOfView?.camera?.orthographicScale ?? 1.6) / bounds.height) : 0
        model.simdOrientation = spin
        model.simdScale = scale
        model.simdPosition = pivot - spin.act(scale * pivot) + [dx * unit, dy * unit, 0]
        let amount = scruffed ? min(1, max(0, scruffAmount.x)) : 0
        for material in bodyMaterials { material.setValue(amount, forKey: "scruff") }
        guard scruffed else { return }

        let swing = min(1.6, max(-1.6, scruffSwing.x))
        let time = Float(CACurrentMediaTime() - scruffStart)
        let held = model.simdPosition + model.simdOrientation.act(model.simdScale * nape)
        model.simdScale.y *= 1 + 0.07 * amount
        let roll = min(0.38, max(-0.38, -amount * swing * 0.21))
        model.simdOrientation = simd_quatf(angle: roll, axis: viewAxis) * model.simdOrientation
        model.simdPosition = held - model.simdOrientation.act(model.simdScale * nape) + [0, 0.08 * amount, 0]
        for (index, paw) in hindPaws.enumerated() {
            let foot = paw.home + [-paw.home.x * 0.28 * amount + amount * swing * 0.04,
                                   -(0.10 + 0.36 * amount) * amount + abs(swing) * amount * 0.015,
                                   0.05 * amount]
            paw.holder.simdPosition = foot
            paw.holder.simdEulerAngles = [0.45 * amount, 0, amount * swing * 0.14]
            paw.holder.simdScale = [1, 1, 1 + 0.3 * amount]
            let leg = legs[index]
            let span = foot - leg.hip
            leg.node.isHidden = amount < 0.02
            leg.node.simdPosition = leg.hip + span * 0.47
            leg.node.simdScale = [0.13, simd_length(span) * 0.53 + 0.03, 0.13]
            leg.node.simdOrientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(span))
        }
        if tailWag == nil { tailHinge?.simdEulerAngles = [0, 0, amount * (-1.8 + 0.3 * swing)] }
        func hang(_ point: SIMD3<Float>) -> SIMD3<Float> {
            model.simdPosition + model.simdOrientation.act(model.simdScale * point)
        }
        for paw in paws {
            let sway = swing * 0.045 + sin(time * 5.2 + paw.side * 0.7) * 0.020
            let bob = abs(swing) * 0.016 + cos(time * 4.6 + paw.side) * 0.012
            position(paw, at: hang([paw.side * 0.31 + sway, 0.46 - 0.28 * amount + bob, 0.60]), from: hang(paw.shoulder))
            paw.hand.simdScale = [0.104, 0.125 * (1 + 0.25 * amount), 0.113]
        }
    }

    private var deskNodes: [SCNNode] {
        keyboardNodes + paws.flatMap { [$0.hand, $0.arm] } + (mouse.map { [$0.node] } ?? [])
    }

    private func spawnBubble(_ legend: String, key: UInt16, above cap: SCNNode, at now: TimeInterval) {
        let (image, aspect) = Self.bubbleImages[legend] ?? Self.makeBubbleImage(legend)
        Self.bubbleImages[legend] = (image, aspect)
        let plane = SCNPlane(width: CGFloat(0.25 * aspect), height: 0.25)
        let ink = SCNMaterial()
        ink.lightingModel = .constant
        ink.diffuse.contents = image
        ink.writesToDepthBuffer = false
        plane.firstMaterial = ink
        let node = SCNNode(geometry: plane)
        node.name = "bubble"
        node.renderingOrder = 40
        node.constraints = [SCNBillboardConstraint()]
        // KuroCat draws popups with depthTest off, over the paws; the orthographic camera lets us
        // slide the plane toward it instead, which keeps its size and screen position.
        node.simdPosition = cap.simdPosition + [0, 0.14, 0] - viewAxis
        node.simdScale = [0.72, 0.72, 1]
        scene?.rootNode.addChildNode(node)
        bubbles.append(Bubble(node: node, key: key, baseY: node.simdPosition.y, at: now))
        if bubbles.count > 5, let old = bubbles.first {
            old.node.removeFromParentNode()
            bubbles.removeFirst()
        }
    }

    private static func makeBubbleImage(_ legend: String) -> (NSImage, Float) {
        let text = NSAttributedString(string: String(legend.prefix(6)), attributes: [
            .font: NSFont.systemFont(ofSize: 48, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 24 / 255, green: 26 / 255, blue: 32 / 255, alpha: 1)
        ])
        let width = max(114, ceil(text.size().width) + 52)
        let image = NSImage(size: NSSize(width: width, height: 110), flipped: false) { rect in
            let box = NSBezierPath(roundedRect: rect.insetBy(dx: 5, dy: 5), xRadius: 24, yRadius: 24)
            NSColor(srgbRed: 251 / 255, green: 250 / 255, blue: 243 / 255, alpha: 1).setFill()
            box.fill()
            NSColor(srgbRed: 36 / 255, green: 38 / 255, blue: 46 / 255, alpha: 1).setStroke()
            box.lineWidth = 6
            box.stroke()
            let extent = text.size()
            text.draw(at: NSPoint(x: rect.midX - extent.width / 2, y: rect.midY - extent.height / 2 + 2))
            return true
        }
        return (image, Float(width / 110))
    }

    func stopTyping() {
        for code in strikes.keys {
            if let cap = caps[code] { setCap(cap, depth: 0) }
        }
        strikes.removeAll()
        for bubble in bubbles { bubble.node.removeFromParentNode() }
        bubbles.removeAll()
        for index in paws.indices where paws[index].strike != nil {
            paws[index].strike = nil
            position(paws[index], at: index == 0 ? leftPawRest() : paws[index].home)
        }
        stopTickerIfIdle()
    }

    func stopPointer() {
        if let mouse, mouse.isAnimating {
            mouse.reset()
            if paws[0].strike == nil { position(paws[0], at: paws[0].home) }
        }
        stopTickerIfIdle()
    }

    private func stopTickerIfIdle() {
        guard mouse?.isAnimating != true, strikes.isEmpty, bubbles.isEmpty, paws.allSatisfy({ $0.strike == nil }),
              purr == nil, lean == nil, tailWag == nil, !scruffed else { return }
        ticker?.invalidate()
        ticker = nil
    }

    private func leftPawRest() -> SIMD3<Float> {
        let home = paws[0].home
        guard let mouse, mouse.grip > 0 else { return home }
        let target = mouse.pawTarget + [0, pawClearance, 0]
        var point = home + (target - home) * mouse.grip
        point.y += 0.16 * sin(.pi * mouse.grip)
        return point
    }

    private func advance(at now: TimeInterval) {
        let mouseWasAnimating = mouse?.isAnimating == true
        mouse?.advance(to: now)

        if scruffed {
            let dt = Float(min(0.05, max(0, now - (lastAdvanceAt ?? now))))
            scruffAmount.step(target: 1, dt: dt)
            let idle = sin(Float(now - scruffStart) * 3.9) * 0.3
            scruffSwing.step(target: min(2, max(-2, -scruffDragVelX * 1.05 + idle)), dt: dt)
            scruffDragVelX *= exp(-5.5 * dt)
            applySpriteMotion(xScale: spriteMotion.xScale, yScale: spriteMotion.yScale,
                              rotation: spriteMotion.rotation, dx: spriteMotion.dx, dy: spriteMotion.dy)
        }
        lastAdvanceAt = now

        if let tailWag {
            let progress = Float((now - tailWag.startedAt) / 1.5)
            if progress >= 1, !tailWag.repeating {
                stopTailWag()
            } else {
                let phase = progress.truncatingRemainder(dividingBy: 1) * .pi
                let sweep = sin(4 * phase) * sin(phase)
                tailHinge?.simdEulerAngles = [0, 0.48 * sweep, 0.27 * sweep]
            }
        }

        if let (at, fromScale) = purr {
            let t = now - at
            if t >= 1.4 {
                model.simdScale = fromScale
                purr = nil
            } else {
                let fade = Float(1 - t / 1.4)
                let pulse = 1 + 0.035 * sin(Float(t) * 12 * .pi) * fade
                model.simdScale = fromScale * SIMD3<Float>(pulse, pulse, 1)
                model.simdEulerAngles.z = 0.05 * sin(Float(t) * 9 * .pi) * fade
            }
        } else if let (at, rightward) = lean {
            let t = now - at
            if t >= 0.5 {
                model.simdPosition.x = 0
                model.simdEulerAngles.z = 0
                lean = nil
            } else {
                let p = sin(Float(t) / 0.5 * .pi) * (rightward ? -0.045 : 0.045)
                model.simdPosition.x = p
                model.simdEulerAngles.z = p * 0.6
            }
        }
        for (key, at) in strikes {
            guard let cap = caps[key] else { continue }
            let t = now - at
            let press = Self.ease((t - 0.036) / (Self.reachEnd - 0.036))
            let lift = Self.ease((t - 0.195) / (Self.releaseEnd - 0.195))
            setCap(cap, depth: press * (1 - lift))
            if t >= Self.releaseEnd { strikes.removeValue(forKey: key) }
        }

        // KuroCat's popup timing: pop in over 120 ms, drift up, and once the key is released fade
        // from 180 ms and drop by 550 ms; a key held longer than 1.2 s loses its bubble anyway.
        for bubble in bubbles {
            let age = now - bubble.at
            let tail = bubble.upAt.map { now - $0 } ?? 0
            let scale = 0.72 + 0.28 * Self.ease(age / 0.12)
            bubble.node.simdScale = [scale, scale, 1]
            bubble.node.simdPosition.y = bubble.baseY + Float(age) * 0.20
            bubble.node.opacity = CGFloat(1 - Self.ease((tail - 0.18) / 0.37))
            if age >= 1.2 || tail >= 0.55 { bubble.node.removeFromParentNode() }
        }
        bubbles.removeAll { now - $0.at >= 1.2 || $0.upAt.map { now - $0 >= 0.55 } == true }

        for index in paws.indices {
            let home = index == 0 ? leftPawRest() : paws[index].home
            guard let strike = paws[index].strike else {
                if index == 0, mouseWasAnimating { position(paws[index], at: home) }
                continue
            }
            let t = now - strike.at
            if t >= Self.restEnd {
                paws[index].strike = nil
                position(paws[index], at: home)
                continue
            }
            var target = strike.cap.simdPosition
            target.y += Self.keyHeight / 2 + pawClearance
            var next: SIMD3<Float>
            if t < Self.reachEnd {
                let p = Self.ease(t / Self.reachEnd)
                next = strike.from + (target - strike.from) * p
                next.y += 0.19 * sin(.pi * p)
            } else {
                let p = Self.ease((t - Self.holdEnd) / (Self.restEnd - Self.holdEnd))
                next = target + (home - target) * p
                next.y += 0.20 * sin(.pi * p)
            }
            position(paws[index], at: next)
        }

        stopTickerIfIdle()
    }

    private static func ease(_ t: TimeInterval) -> Float {
        let u = Float(min(1, max(0, t)))
        return u * u * (3 - 2 * u)
    }

    private func position(_ paw: Paw, at point: SIMD3<Float>, from shoulder: SIMD3<Float>? = nil) {
        let shoulder = shoulder ?? paw.shoulder
        paw.hand.simdPosition = point
        let span = point - shoulder
        paw.arm.simdPosition = shoulder + span * 0.47
        paw.arm.simdScale = [0.109, simd_length(span) * 0.53 + 0.029, 0.109]
        paw.arm.simdOrientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(span))
    }

    private func setCap(_ cap: SCNNode, depth: Float) {
        cap.simdPosition.y = Self.keyRestY - Self.keyTravel * depth
        let material = depth > 0 ? pressedMaterial : (restMaterial[ObjectIdentifier(cap)] ?? capMaterial)
        if cap.geometry?.firstMaterial !== material { cap.geometry?.firstMaterial = material }
    }

    private func addLight(_ type: SCNLight.LightType, _ intensity: CGFloat, angles: SIMD3<Float> = .zero) {
        let node = SCNNode()
        let light = SCNLight()
        light.type = type
        light.intensity = intensity
        node.light = light
        node.simdEulerAngles = angles
        scene?.rootNode.addChildNode(node)
    }

    private static func material(_ hex: UInt32, glow: UInt32? = nil) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = deskColor(hex)
        if let glow { material.emission.contents = deskColor(glow) }
        return material
    }

    /// KuroCat's 3D gaming headset, ported from `catEngine3d.buildGamingHeadset`: an arched
    /// headband behind the ears, plush over-ear cups and a boom mic on the cat's left.
    private static func addHeadset(to model: SCNNode) {
        let scale: Float = 0.92
        // Head centre in the cat's own space: the eye line sits 0.105 above it in KuroCat's rig.
        let head = SCNNode()
        head.name = "headset"
        head.simdPosition = [0, 1.515 - 0.105 * scale, -0.04]
        head.simdScale = [scale, scale, scale]
        model.addChildNode(head)

        let shell = material(0x242934), pad = material(0x384050)
        let metal = material(0xa2afc4), boom = material(0x202530)
        let led = material(0xd4f53d, glow: 0xd4f53d), micLED = material(0x52f7d4, glow: 0x52f7d4)

        /// Centripetal-ish Catmull-Rom through the headband's control points.
        func arch(_ points: [SIMD3<Float>], steps: Int) -> [SIMD3<Float>] {
            guard points.count > 2 else { return points }
            var result: [SIMD3<Float>] = []
            for index in 0..<(points.count - 1) {
                let p0 = points[max(0, index - 1)], p1 = points[index]
                let p2 = points[index + 1], p3 = points[min(points.count - 1, index + 2)]
                for step in 0..<steps {
                    let t = Float(step) / Float(steps)
                    let t2 = t * t, t3 = t2 * t
                    result.append(0.5 * ((2 * p1) + (-p0 + p2) * t
                                         + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
                                         + (-p0 + 3 * p1 - 3 * p2 + p3) * t3))
                }
            }
            result.append(points[points.count - 1])
            return result
        }

        func tube(_ points: [SIMD3<Float>], _ radius: Float, _ material: SCNMaterial, from: Int = 0, to: Int? = nil) -> [SCNNode] {
            let end = to ?? (points.count - 1)
            guard end > from else { return [] }
            return (from..<end).map { tubeSegment(from: points[$0], to: points[$0 + 1], radius, material) }
        }

        let bandPoints = arch([
            [-0.70, 0.04, -0.035], [-0.655, 0.31, -0.090], [-0.37, 0.475, -0.130],
            [0, 0.510, -0.140], [0.37, 0.475, -0.130], [0.655, 0.31, -0.090], [0.70, 0.04, -0.035],
        ], steps: 6)
        for node in tube(bandPoints, 0.050, shell) { head.addChildNode(node) }

        let crown = bandPoints.count / 3
        let cushion = bandPoints.map { [$0.x * 0.96, $0.y - 0.036, $0.z + 0.012] as SIMD3<Float> }
        for node in tube(cushion, 0.032, pad, from: crown, to: bandPoints.count - crown) { head.addChildNode(node) }
        for node in tube(bandPoints, 0.052, metal, from: 1, to: 4) { head.addChildNode(node) }
        for node in tube(bandPoints, 0.052, metal, from: bandPoints.count - 5, to: bandPoints.count - 2) {
            head.addChildNode(node)
        }

        for side: Float in [-1, 1] {
            let cup = SCNNode()
            cup.simdPosition = [side * 0.70, 0.005, 0.005]
            cup.simdEulerAngles = [0, side * 0.08, -side * 0.10]
            head.addChildNode(cup)

            func part(_ geometry: SCNGeometry, _ material: SCNMaterial, at position: SIMD3<Float>,
                      rotateY: Float = 0, rotateZ: Float = 0, scale: SIMD3<Float> = [1, 1, 1]) {
                geometry.firstMaterial = material
                let node = SCNNode(geometry: geometry)
                node.simdPosition = position
                node.simdEulerAngles = [0, rotateY, rotateZ]
                node.simdScale = scale
                cup.addChildNode(node)
            }

            let cushion = SCNTorus(ringRadius: 0.163, pipeRadius: 0.065)
            cushion.ringSegmentCount = 20
            part(cushion, pad, at: .zero, rotateY: .pi / 2, scale: [0.95, 1.18, 0.94])

            part(SCNSphere(radius: 0.207), shell, at: [side * 0.048, 0, 0], scale: [0.56, 1.12, 0.90])
            part(SCNTorus(ringRadius: 0.174, pipeRadius: 0.025), metal, at: [side * 0.068, 0, 0],
                 rotateY: .pi / 2, scale: [0.85, 1.12, 0.91])

            let cap = SCNCylinder(radius: 0.082, height: 0.036)
            cap.radialSegmentCount = 14
            part(cap, metal, at: [side * 0.132, 0, 0], rotateZ: .pi / 2, scale: [1, 1.08, 0.92])

            part(SCNTorus(ringRadius: 0.100, pipeRadius: 0.016), led, at: [side * 0.152, 0, 0],
                 rotateY: .pi / 2, scale: [1, 1.10, 0.92])
            part(SCNSphere(radius: 0.027), led, at: [side * 0.160, 0, 0], scale: [0.45, 1, 1])

            let yoke = SCNCylinder(radius: 0.044, height: 0.10)
            yoke.radialSegmentCount = 10
            part(yoke, metal, at: [side * 0.032, 0.215, -0.025], rotateZ: side * 0.16)
        }

        let micPoints = arch([
            [-0.64, -0.065, 0.075], [-0.585, -0.148, 0.31], [-0.415, -0.168, 0.495], [-0.235, -0.132, 0.562],
        ], steps: 6)
        for node in tube(micPoints, 0.017, boom) { head.addChildNode(node) }
        head.addChildNode(tubeSegment(from: [-0.62, -0.06, 0.09], to: [-0.66, -0.07, 0.06], 0.032, metal))
        let tip = SCNNode(geometry: SCNSphere(radius: 0.044))
        tip.geometry?.firstMaterial = pad
        tip.simdPosition = [-0.222, -0.128, 0.568]
        tip.simdScale = [1.32, 0.88, 0.88]
        head.addChildNode(tip)
        let micDot = SCNNode(geometry: SCNSphere(radius: 0.014))
        micDot.geometry?.firstMaterial = micLED
        micDot.simdPosition = [-0.172, -0.118, 0.588]
        head.addChildNode(micDot)
    }

    private static func tubeSegment(from: SIMD3<Float>, to: SIMD3<Float>, _ radius: Float,
                                    _ material: SCNMaterial) -> SCNNode {
        let span = to - from
        let tube = SCNCylinder(radius: CGFloat(radius), height: CGFloat(simd_length(span)))
        tube.radialSegmentCount = 10
        tube.firstMaterial = material
        let node = SCNNode(geometry: tube)
        node.simdPosition = (from + to) / 2
        node.simdOrientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(span))
        return node
    }

    /// KuroCat's optional 3D collar: an open band round the neck and a gold bell at the front.
    private static func addCollar(to model: SCNNode, color: UInt32) {
        let radius: Float = 0.60
        let zScale: Float = 0.82
        let collar = SCNNode()
        collar.name = "collar"
        collar.simdPosition = [0, 1.195, 0]
        model.addChildNode(collar)
        let band = material(color)

        var previous: SIMD3<Float>?
        let steps = 24
        for step in 0...steps {
            let angle = -1.35 + 2.7 * Float(step) / Float(steps)
            let point = SIMD3<Float>(sin(angle) * (radius + 0.012),
                                     0.012 * (1 - cos(angle)),
                                     cos(angle) * (radius + 0.012) * zScale)
            if let previous { collar.addChildNode(tubeSegment(from: previous, to: point, 0.030, band)) }
            previous = point
        }

        let bell = SCNNode()
        bell.simdPosition = [0, 0.012, (radius + 0.044) * zScale]
        collar.addChildNode(bell)
        let hang = SCNNode()
        hang.simdPosition = [0, -0.084, 0]
        bell.addChildNode(hang)
        let ball = SCNNode(geometry: SCNSphere(radius: 0.068))
        ball.geometry?.firstMaterial = material(0xEDB938)
        hang.addChildNode(ball)
        let loop = SCNNode(geometry: SCNTorus(ringRadius: 0.019, pipeRadius: 0.006))
        loop.geometry?.firstMaterial = material(0x1D1D1B)
        loop.simdPosition = [0, 0.077, 0]
        loop.simdEulerAngles.x = .pi / 2
        hang.addChildNode(loop)
        let slit = SCNNode(geometry: SCNBox(width: 0.068, height: 0.013, length: 0.004, chamferRadius: 0.002))
        slit.geometry?.firstMaterial = material(0x1D1D1B)
        slit.simdPosition = [0, -0.020, 0.062]
        slit.simdEulerAngles.x = -0.33
        hang.addChildNode(slit)
    }

    private static func makeKeyboard(in root: SCNNode, desk: DeskConfig, accent: SCNMaterial)
        -> (board: SCNNode, legends: [UInt16: String], caps: [UInt16: SCNNode], keys: [SCNNode]) {
        let style = desk.style
        let width = 0.177
        let pitch = 0.148
        let back = 0.625
        let rows = desk.layout.rows
        let centre = back + rows * pitch / 2
        let base = SCNBox(width: 15 * width + 0.084, height: 0.096, length: rows * pitch + 0.064, chamferRadius: 0.044)
        base.firstMaterial = material(style.board)
        let board = SCNNode(geometry: base)
        board.position = SCNVector3(0, 0.046, centre)
        root.addChildNode(board)
        var legends: [UInt16: String] = [:]
        var caps: [UInt16: SCNNode] = [:]
        var keyNodes: [SCNNode] = []
        let capMaterial = material(style.cap)

        func add(_ code: UInt16?, _ legend: String, column: Double, row: Double, units: Double, keyRows: Double = 1) {
            let w = units * width - 0.015
            let d = keyRows * pitch - 0.012
            let box = SCNBox(width: w, height: CGFloat(keyHeight), length: d, chamferRadius: 0.013)
            let accented = code.map { accentCodes.contains($0) } ?? false
            box.firstMaterial = accented ? accent : capMaterial
            let node = SCNNode(geometry: box)
            // "Facing the cat": the space bar sits at the cat's paws and the esc row nearest the
            // viewer, so the typist's layout is mirrored about the board centre.
            let x = (column + units / 2 - 7.5) * width
            let z = back + (row + keyRows / 2) * pitch
            node.simdPosition = [Float(desk.facesCat ? -x : x), keyRestY, Float(desk.facesCat ? 2 * centre - z : z)]
            keyNodes.append(node)  // includes the unlabelled F-row filler, which has no key code
            if let code {
                node.name = "key-\(code)"
                caps[code] = node
                legends[code] = legend.isEmpty ? "␣" : legend  // only the space bar has no legend
            }
            if !legend.isEmpty {
                let label = SCNPlane(width: w * 0.88, height: d * 0.84)
                let size = NSSize(width: 64 * w / d, height: 64)
                let image = NSImage(size: size, flipped: false) { rect in
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 39, weight: .semibold),
                        .foregroundColor: accented ? style.accentInk : style.ink
                    ]
                    let text = NSAttributedString(string: legend, attributes: attributes)
                    let extent = text.size()
                    text.draw(at: NSPoint(x: rect.midX - extent.width / 2, y: rect.midY - extent.height / 2))
                    return true
                }
                let ink = SCNMaterial()
                ink.lightingModel = .constant
                ink.diffuse.contents = image
                ink.writesToDepthBuffer = false
                label.firstMaterial = ink
                let legendNode = SCNNode(geometry: label)
                legendNode.simdPosition.y = Self.keyHeight / 2 + 0.004
                legendNode.simdEulerAngles.x = -.pi / 2
                node.addChildNode(legendNode)
            }
            root.addChildNode(node)
        }

        func row(_ index: Int, _ specs: [(UInt16, String, Double)]) {
            var column = 0.0
            for (code, label, units) in specs {
                add(code, label, column: column, row: Double(index), units: units)
                column += units
            }
        }

        func keys(_ codes: [UInt16], _ labels: String) -> [(UInt16, String, Double)] {
            zip(codes, labels).map { ($0, String($1), 1) }
        }

        // Physical macOS ANSI positions, never characters produced by the input method.
        let numberRow = keys([18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24], "1234567890-=")
        let letterRow = keys([12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30], "QWERTYUIOP[]")
        let homeRow = keys([0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39], "ASDFGHJKL;'")
        let bottomRow = keys([6, 7, 8, 9, 11, 45, 46, 43, 47, 44], "ZXCVBNM,./")

        switch desk.layout {
        case .full:
            let fKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
            row(0, [(53, "esc", 1.5)] + fKeys.enumerated().map { ($1, "F\($0 + 1)", 13.5 / 13) })
            add(nil, "•", column: 15 - 13.5 / 13, row: 0, units: 13.5 / 13)
            row(1, keys([50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24], "`1234567890-=") + [(51, "⌫", 2)])
            row(2, [(48, "⇥", 1.5)] + letterRow + [(42, "\\", 1.5)])
            row(3, [(57, "⇪", 1.75)] + homeRow + [(36, "↵", 2.25)])
            row(4, [(56, "⇧", 2.25)] + bottomRow + [(60, "⇧", 2.75)])
            row(5, [(63, "fn", 1), (59, "⌃", 1), (58, "⌥", 1), (55, "⌘", 1.25),
                    (49, "", 5.5), (54, "⌘", 1.25), (61, "⌥", 1), (123, "←", 1)])
            add(126, "↑", column: 13, row: 5, units: 1, keyRows: 0.5)
            add(125, "↓", column: 13, row: 5.5, units: 1, keyRows: 0.5)
            add(124, "→", column: 14, row: 5, units: 1)
        case .compact:
            // KuroCat's 65%: no F row, one arrow row, modifier widths per SPACE_ROW_65_MAC.
            row(0, [(53, "esc", 1)] + numberRow + [(51, "⌫", 2)])
            row(1, [(48, "⇥", 1.5)] + letterRow + [(42, "\\", 1.5)])
            row(2, [(57, "⇪", 1.75)] + homeRow + [(36, "↵", 2.25)])
            row(3, [(56, "⇧", 2.25)] + bottomRow + [(60, "⇧", 2.75)])
            row(4, [(59, "⌃", 1.25), (58, "⌥", 1.25), (55, "⌘", 1.25), (49, "", 5.25),
                    (54, "⌘", 1), (61, "⌥", 1), (123, "←", 1), (125, "↓", 1), (126, "↑", 1), (124, "→", 1)])
        }
        return (board, legends, caps, keyNodes)
    }
}
