import AppKit
import Carbon
import Darwin
import Foundation
import RenderEngine
import SceneKit
import SpriteKit

private func cpuSeconds() -> Double {
    var usage = rusage()
    precondition(getrusage(RUSAGE_SELF, &usage) == 0)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
        + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
}

@main
struct RenderEngineChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let frame = NSRect(x: 180, y: 160, width: 72, height: 72)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let view = SKView(frame: NSRect(origin: .zero, size: frame.size))
        view.allowsTransparency = true
        view.ignoresSiblingOrder = true
        panel.contentView = view
        panel.orderFrontRegardless()
        let manifest = SpritePackLoader.loadBundledManifest()
        precondition(manifest.states["idle"]?.frames.count == 1)
        let scene = PetScene(size: frame.size, manifest: manifest)
        let key = "RenderEngine.IdleBreathing"
        view.presentScene(scene)
        Task { @MainActor in
            @MainActor func settle() async { try! await Task.sleep(for: .milliseconds(350)) }
            @MainActor func checkIdle() {
                precondition(!view.isPaused && !scene.isPaused, "Visible idle must refresh its Metal drawable, not freeze an old frame")
                precondition(view.preferredFramesPerSecond == 15, "Only the static drawable refresh is reduced; compositor breathing stays smooth")
                precondition(view.layer?.animation(forKey: key) != nil, "Breathing must keep running in the compositor")
                precondition(view.layer?.magnificationFilter == .nearest
                    && scene.petNode.texture?.filteringMode == .nearest
                    && scene.petNode.texture?.usesMipmaps == false,
                    "Pixel art must retain nearest-neighbour scaling")
                precondition(scene.petNode.size == scene.size && abs(abs(scene.petNode.xScale) - 1) < 0.0001
                    && abs(scene.petNode.yScale - 1) < 0.0001, "Idle must restore the sprite's proportions after squashing effects")
                let transform = view.layer!.presentation()!.transform
                precondition(abs(transform.m11 - 1) < 0.0001 && (0.9799...1.0601).contains(transform.m22),
                    "Compositor breathing must not flatten or widen the pet")
            }
            await settle()
            precondition(!view.isPaused && view.preferredFramesPerSecond == 15, "Static fallback must remain responsive")
            scene.playAnimation(for: .idle)
            scene.playActionCombo(for: .danceCombo)
            await settle()
            precondition(!view.isPaused && view.preferredFramesPerSecond == 60 && view.layer?.animation(forKey: key) == nil,
                         "An old pending idle settle must not freeze a new combo")
            scene.playAnimation(for: .idle)
            precondition(!view.isPaused, "Idle must continue drawing the restored texture")
            await settle()
            checkIdle()
            let loop = view.layer!.animation(forKey: key) as! CABasicAnimation
            precondition(loop.duration == 1.6 && loop.autoreverses && loop.repeatCount.isInfinite)
            let high = (loop.fromValue as! NSValue).caTransform3DValue
            let low = (loop.toValue as! NSValue).caTransform3DValue
            precondition(abs(high.m22 - 1.06) < 0.0001 && abs(low.m22 - 0.98) < 0.0001)
            let center = (0.5 - view.layer!.anchorPoint.y) * view.bounds.height
            precondition(abs(center * high.m22 + high.m42 - center) < 0.0001, "Scale around the pet, not AppKit's bottom-left anchor")
            let y = view.layer!.presentation()!.transform.m22
            await settle()
            precondition(abs(view.layer!.presentation()!.transform.m22 - y) > 0.001, "A paused SKView must still visibly breathe")
            precondition(scene.petNode.texture != nil && scene.petNode.yScale == 1)
            let cpu = cpuSeconds(), start = ProcessInfo.processInfo.systemUptime
            try! await Task.sleep(for: .seconds(8))
            print(String(format: "Single-frame idle CPU: %.2f%% (diagnostic, not a CI threshold)",
                (cpuSeconds() - cpu) / (ProcessInfo.processInfo.systemUptime - start) * 100))
            checkIdle()
            let originalOrigin = panel.frame.origin
            for screen in NSScreen.screens {
                panel.setFrameOrigin(screen.visibleFrame.origin)
                await settle()
                checkIdle()
                if let metal = view.layer as? CAMetalLayer {
                    let pixels = view.bounds.width * panel.backingScaleFactor
                    precondition(abs(metal.drawableSize.width - pixels) < 1
                        && abs(metal.drawableSize.height - pixels) < 1, "Cross-display moves must preserve the drawable's aspect ratio and backing scale")
                }
            }
            panel.setFrameOrigin(originalOrigin)
            await settle()

            scene.playAnimation(for: .stretch)
            try! await Task.sleep(for: .milliseconds(200))
            precondition(scene.petNode.yScale < 0.98, "Exercise an actual squashing effect before interrupting it")
            scene.playAnimation(for: .idle)
            await settle()
            checkIdle()
            let beginTime = view.layer!.animation(forKey: key)!.beginTime
            precondition(scene.setFacing(.left))
            precondition(!view.isPaused, "Facing changes must redraw even during composited idle")
            await settle()
            checkIdle()
            precondition(scene.petNode.xScale < 0 && view.layer!.animation(forKey: key)!.beginTime == beginTime,
                         "Redraw must not restart the breathing cycle")

            scene.setRotation(.pi / 8)
            precondition(!view.isPaused && view.preferredFramesPerSecond == 60 && view.layer!.animation(forKey: key) == nil,
                         "Rotation returns to full-cadence SpriteKit, preserving transform order")
            await settle()
            precondition(abs(scene.petNode.zRotation - .pi / 8) < 0.0001)
            scene.playAnimation(for: .idle)
            await settle()
            checkIdle()
            scene.resumeRendering() // Same wake-up used by real mouse-down/drag/game entry points.
            precondition(!view.isPaused && !scene.isPaused && view.layer!.animation(forKey: key) == nil)
            precondition(scene.petNode.action(forKey: "RenderEngine.PetEffect") != nil, "Waking without an immediate state change must not lose breathing")
            scene.playAnimation(for: .react)
            await settle()
            precondition(view.layer!.animation(forKey: key) == nil, "Actions must not inherit the idle transform")

            scene.playAnimation(for: .idle)
            await settle()
            scene.setRenderingVisible(false)
            precondition(view.isPaused && view.layer!.animation(forKey: key) == nil, "Hidden pets must stop both renderers")
            scene.setRenderingVisible(true)
            await settle()
            checkIdle()

            scene.size = NSSize(width: 96, height: 96)
            view.setFrameSize(scene.size)
            scene.petNode.position = CGPoint(x: 48, y: 48)
            scene.petNode.size = scene.size
            scene.refreshStaticFrame()
            precondition(view.layer!.animation(forKey: key) == nil && !view.isPaused, "Resize must discard the old-size layer transform")
            scene.playAnimation(for: .idle)
            await settle()
            checkIdle()
            scene.loadSpritePack(from: nil)
            precondition(!view.isPaused && view.layer!.animation(forKey: key) == nil, "Pack changes must draw the new texture")
            scene.playAnimation(for: .idle)
            await settle()
            checkIdle()
            let idleLayer = view.layer!
            view.presentScene(nil)
            precondition(idleLayer.animation(forKey: key) == nil && idleLayer.magnificationFilter == .linear,
                         "Detaching must remove compositor animations and restore the original filter")
            view.presentScene(scene)
            scene.playAnimation(for: .idle)
            await settle()
            checkIdle()

            do {
                let illustration = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try! FileManager.default.createDirectory(at: illustration, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: illustration) }
                let frameURL = SpritePackLoader.bundledSpritePackDirectory(named: SpritePackLoader.cavalierPosesPackID)!
                    .appendingPathComponent("idle.png")
                try! FileManager.default.copyItem(at: frameURL, to: illustration.appendingPathComponent("idle.png"))
                let pack = SpriteManifest(name: "Illustration", version: "1", states: [
                    "idle": .init(frames: ["idle"], frameInterval: 0.2, loop: true)
                ], pixelArt: false)
                try! JSONEncoder().encode(pack).write(to: illustration.appendingPathComponent("manifest.json"))
                scene.loadSpritePack(from: illustration)
                scene.playAnimation(for: .idle)
                await settle()
                precondition(scene.petNode.texture?.filteringMode == .linear
                    && scene.petNode.texture?.usesMipmaps == true
                    && view.layer?.magnificationFilter == .linear
                    && view.layer?.animation(forKey: key) != nil && view.preferredFramesPerSecond == 15,
                    "Illustrations must sample smoothly without losing low-cadence breathing")
                scene.loadSpritePack(from: nil)
                scene.playAnimation(for: .idle)
                await settle()
                checkIdle()
                print("PASS: illustration filtering and pixel-art restoration after switching packs")
            }

            var states = manifest.states
            states["idle"] = .init(frames: ["pet_idle_0", "pet_sleep_0"], frameInterval: 0.2, loop: true)
            let multiple = PetScene(size: view.bounds.size, manifest: SpriteManifest(name: "Fixture", version: "1", states: states))
            view.presentScene(multiple)
            multiple.playAnimation(for: .idle)
            await settle()
            precondition(!view.isPaused && view.preferredFramesPerSecond == 60 && view.layer!.animation(forKey: key) == nil,
                         "Multi-frame idle keeps its original SpriteKit animation")
            // Every coat is a pack of its own and carries the KuroCat licence, sounds and fallback sprites.
            let coatIDs = SpritePackLoader.catPackCoats.keys.sorted()
            precondition(coatIDs.count == 6)
            var siamese: SpriteManifest?
            for coatID in coatIDs {
                precondition(SpritePackLoader.builtInPackIDs.contains(coatID), "\(coatID) must ship built in")
                let coatPack = SpritePackLoader.bundledSpritePackDirectory(named: coatID)!
                guard case .valid(let coat) = SpritePackValidator.validate(directory: coatPack) else {
                    preconditionFailure("\(coatID) must ship with its manifest and referenced sprites")
                }
                precondition(coat.states["pawTap"]?.frames.count == 10, "\(coatID) keeps the paw-tap sprites")
                precondition(FileManager.default.fileExists(atPath: coatPack.appendingPathComponent("LICENSE-KuroCat.txt").path),
                             "\(coatID) keeps the KuroCat licence")
                guard let sounds = coat.sounds, let typing = sounds["typing0"] else {
                    preconditionFailure("\(coatID) keeps the typing sounds map")
                }
                precondition(FileManager.default.fileExists(atPath: coatPack.appendingPathComponent(typing).path),
                             "\(coatID) must ship the audio files its manifest lists")
                if coatID == "CatSiamese" { siamese = coat }
            }
            let pack = SpritePackLoader.bundledSpritePackDirectory(named: "CatSiamese")!
            guard let siamese else { preconditionFailure("CatSiamese must ship") }
            view.presentScene(scene)
            scene.loadSpritePack(from: pack)
            scene.playAnimation(for: .sit)
            await settle()
            let restingTexture = scene.petNode.texture!
            precondition(restingTexture.size() == NSSize(width: 384, height: 384))
            scene.reactToTyping(restoring: .sit)
            let firstTap = scene.petNode.texture!
            precondition(firstTap !== restingTexture, "A typing pulse must show a rendered paw frame")
            try! await Task.sleep(for: .milliseconds(170))
            for _ in 0..<10 where scene.petNode.texture === firstTap {
                try! await Task.sleep(for: .milliseconds(30))
            }
            precondition(scene.petNode.texture !== firstTap && scene.petNode.texture !== restingTexture,
                         "A typing pulse must advance through the paw frames")
            scene.reactToTyping(restoring: .sit)
            // The pulse runs 10 frames x 0.055 s; poll instead of racing that exact duration.
            for _ in 0..<20 where scene.petNode.texture !== restingTexture {
                try! await Task.sleep(for: .milliseconds(50))
            }
            precondition(scene.petNode.texture === restingTexture, "Paws must settle back to the desktop pose")
            await settle()
            scene.reactToTyping(restoring: .sit)
            scene.stopTypingReaction()
            precondition(scene.petNode.texture === restingTexture, "Disabling must stop a pulse immediately")
            await settle()
            scene.reactToTyping(restoring: .sit)
            scene.playAnimation(for: .drag)
            let dragTexture = scene.petNode.texture!
            scene.stopTypingReaction()
            precondition(scene.petNode.texture === dragTexture && dragTexture !== restingTexture,
                         "A newer animation must own the sprite after interrupting a typing pulse")
            scene.setRenderingVisible(false)
            scene.reactToTyping(restoring: .sit)
            precondition(scene.petNode.texture === dragTexture, "A hidden pet must not start a typing pulse")
            print("PASS: bundled Siamese sprites and license; tap cadence, pose restore, disable, interruption and hidden state")
            await checkLiveSiamese(in: view, panel: panel, pack: pack, manifest: manifest)
            await checkKimiCat(in: view)
            await checkDeskOptions(in: view)

            let unattached = PetScene(size: frame.size, manifest: manifest)
            unattached.playAnimation(for: .idle)
            precondition(unattached.petNode.action(forKey: "RenderEngine.PetEffect") != nil, "Unattached previews retain the existing fallback")
            multiple.setRenderingVisible(false)
            panel.orderOut(nil)
            print("PASS: real SpriteKit/Core Animation breathing, live idle refresh, proportions, cross-display drawable scale, interrupted squash, cadence, redraw, facing, rotation, wake/actions, resize, pack, visibility, detach and multi-frame fallback; no production data read")
            app.stop(nil)
            app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        app.run()
    }

    /// KimiCat: same cat rig, but the desk comes back with a pink board and a black mouse.
    @MainActor
    private static func checkKimiCat(in view: SKView) async {
        guard let pack = SpritePackLoader.bundledSpritePackDirectory(named: SpritePackLoader.kimiCatPackID),
              let manifest = try? SpritePackLoader.loadManifest(from: pack),
              case .valid = SpritePackValidator.validate(directory: pack) else {
            preconditionFailure("KimiCat must ship as a valid built-in pack")
        }
        let scene = PetScene(size: view.bounds.size, manifest: manifest, usesLiveModel: true)
        view.presentScene(scene)
        scene.loadSpritePack(from: pack)
        scene.playAnimation(for: .type)
        guard let live = view.subviews.compactMap({ $0 as? SCNView }).first,
              let root = live.scene?.rootNode,
              let cap = root.childNode(withName: "key-\(kVK_ANSI_Q)", recursively: false)
        else { preconditionFailure("KimiCat must mount the live cat with its desk") }
        precondition(scene.petNode.isHidden && scene.supportsPointerCompanion && !live.isHidden)
        try! await Task.sleep(for: .milliseconds(320))

        func color(of node: SCNNode?) -> NSColor? {
            node?.geometry?.firstMaterial?.diffuse.contents as? NSColor
        }
        precondition(color(of: cap).map { $0.redComponent > 0.8 && $0.greenComponent < 0.5 && $0.blueComponent > 0.4 } == true,
                     "KimiCat's keycaps must be pink")
        precondition(color(of: root.childNode(withName: "key-0", recursively: false))
                       .map { $0.greenComponent > 0.8 && $0.blueComponent < 0.7 } == true,
                     "KuroCat accents W/A/S/D and Return")
        let dome = root.childNode(withName: "mouse", recursively: false)?
            .childNode(withName: "mouse-dome", recursively: false)
        precondition(color(of: dome).map { $0.brightnessComponent < 0.3 } == true, "KimiCat's mouse must be black")

        let restY = cap.simdPosition.y
        scene.reactToTyping(keyCode: UInt16(kVK_ANSI_Q), restoring: .type)
        try! await Task.sleep(for: .milliseconds(120))
        precondition(cap.simdPosition.y < restY - 0.02, "KimiCat must still press the keycap it was given")
        try! await Task.sleep(for: .milliseconds(360))
        precondition(cap.simdPosition.y == restY, "The cap must settle back after the strike")

        view.presentScene(nil)
        print("PASS: KimiCat sprites, live cat, pink keycaps, black mouse and typing")
    }

    /// KuroCat's desk knobs: 65% vs full-size, facing the cat or the viewer, headset and collar.
    @MainActor
    private static func checkDeskOptions(in view: SKView) async {
        guard let pack = SpritePackLoader.bundledSpritePackDirectory(named: SpritePackLoader.kimiCatPackID),
              let manifest = try? SpritePackLoader.loadManifest(from: pack) else {
            preconditionFailure("KimiCat must be installed")
        }
        let scene = PetScene(size: view.bounds.size, manifest: manifest, usesLiveModel: true)
        view.presentScene(scene)
        scene.loadSpritePack(from: pack)
        func live() -> (SCNView, SCNNode) {
            guard let live = view.subviews.compactMap({ $0 as? SCNView }).first,
                  let root = live.scene?.rootNode else { preconditionFailure("KimiCat must mount") }
            return (live, root)
        }
        func caps(_ root: SCNNode) -> [SCNNode] {
            root.childNodes.filter { $0.name?.hasPrefix("key-") == true }
        }

        try! await Task.sleep(for: .milliseconds(260))
        var (_, root) = live()
        precondition(caps(root).count == 63 && root.childNode(withName: "headset", recursively: true) != nil,
                     "KimiCat's default desk is the 65% board with the headset on")

        scene.setDesk(layout: "full", facesCat: false, headset: false, collar: "red")
        try! await Task.sleep(for: .milliseconds(260))
        (_, root) = live()
        precondition(caps(root).count == 77, "The full-size board must carry the F row")
        precondition(root.childNode(withName: "key-\(kVK_F12)", recursively: false) != nil)
        precondition(root.childNode(withName: "headset", recursively: true) == nil, "The headset must switch off")
        precondition(root.childNode(withName: "collar", recursively: true) != nil, "The collar must switch on")
        let space = root.childNode(withName: "key-\(kVK_Space)", recursively: false)!
        let esc = root.childNode(withName: "key-\(kVK_Escape)", recursively: false)!
        precondition(space.simdPosition.z > esc.simdPosition.z,
                     "Facing the viewer puts the space bar nearest the viewer")
        precondition(root.childNode(withName: "key-\(kVK_ANSI_Q)", recursively: false)!.simdPosition.x
                     < root.childNode(withName: "key-\(kVK_ANSI_W)", recursively: false)!.simdPosition.x,
                     "Facing the viewer restores the typist's left-to-right order")

        scene.setDesk(layout: "compact", facesCat: true, headset: true, collar: "none")
        try! await Task.sleep(for: .milliseconds(260))
        (_, root) = live()
        precondition(caps(root).count == 63 && root.childNode(withName: "collar", recursively: true) == nil)
        view.presentScene(nil)
        print("PASS: desk knobs — 65%/full board, cat/viewer facing, headset and collar")
    }

    @MainActor
    private static func checkLiveSiamese(in view: SKView, panel: NSPanel, pack: URL, manifest: SpriteManifest) async {
        let scene = PetScene(size: view.bounds.size, manifest: manifest, usesLiveModel: true)
        view.presentScene(scene)
        scene.loadSpritePack(from: pack)
        scene.playAnimation(for: .type)

        guard let live = view.subviews.compactMap({ $0 as? SCNView }).first,
              let root = live.scene?.rootNode else { preconditionFailure("Bundled 3D scene did not mount") }
        precondition(live.window === panel && !live.isHidden && scene.petNode.isHidden && !live.rendersContinuously)
        try! await Task.sleep(for: .milliseconds(350))

        // The native view has a transparent canvas and visible geometry, not just a loadable asset.
        let image = NSBitmapImageRep(data: live.snapshot().tiffRepresentation!)!
        precondition(image.colorAt(x: 0, y: 0)!.alphaComponent < 0.01)
        precondition(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)!.alphaComponent > 0.99)

        @MainActor func key(_ code: Int) -> SCNNode {
            root.childNode(withName: "key-\(code)", recursively: false)!
        }
        let caps = root.childNodes.filter { $0.name?.hasPrefix("key-") == true }
        precondition(caps.count == 77 && Set(caps.compactMap(\.name)).count == 77)
        let restY = key(kVK_ANSI_A).simdPosition.y
        // KuroCat's cat-facing board: the typist's layout is mirrored, so the space bar sits at the
        // cat's paws and the esc row nearest the viewer.
        precondition(key(kVK_ANSI_A).simdPosition.x < key(kVK_ANSI_Q).simdPosition.x + 0.06)
        precondition(key(kVK_ANSI_A).simdPosition.z < key(kVK_ANSI_Q).simdPosition.z)
        precondition(key(kVK_UpArrow).simdPosition.x == key(kVK_DownArrow).simdPosition.x)
        precondition(key(kVK_UpArrow).simdPosition.z > key(kVK_DownArrow).simdPosition.z)
        precondition(key(kVK_Command).simdPosition.x > key(kVK_Space).simdPosition.x)
        precondition(key(kVK_RightCommand).simdPosition.x < key(kVK_Space).simdPosition.x)
        precondition(key(kVK_Space).simdPosition.z < key(kVK_Escape).simdPosition.z,
                     "The space bar must be on the cat's side of the board, not the viewer's")

        let paws = ["paw-left", "paw-right"].map { root.childNode(withName: $0, recursively: false)! }
        let homes = paws.map(\.simdPosition)
        let tail = root.childNode(withName: "tail-hinge", recursively: true)!
        let cat = root.childNode(withName: "cat", recursively: false)!
        let restingCat = cat.simdPosition
        scene.playAnimation(for: .tailWag)
        for _ in 0..<25 where abs(tail.simdEulerAngles.z) < 0.12 {
            try! await Task.sleep(for: .milliseconds(20))
        }
        precondition(abs(tail.simdEulerAngles.z) >= 0.12, "The live tail must visibly swing, not scale the whole cat")
        precondition(cat.simdPosition == restingCat && cat.simdScale == SIMD3<Float>(repeating: 1)
                     && !key(kVK_ANSI_A).isHidden && paws.map(\.simdPosition) == homes,
                     "Wagging the tail must leave the cat and desk in place")
        try! await Task.sleep(for: .milliseconds(1500))
        precondition(tail.simdEulerAngles == .zero, "The one-shot wag must settle back to the resting pose")
        precondition(scene.setInputGuardWag(true))
        scene.playAnimation(for: .idle) // A normal pose update must not end the guard feedback.
        scene.playAnimation(for: .tailWag) // A regular reaction must not replace the repeating wag.
        try! await Task.sleep(for: .milliseconds(1620))
        for _ in 0..<36 where abs(tail.simdEulerAngles.z) < 0.12 {
            try! await Task.sleep(for: .milliseconds(20))
        }
        precondition(abs(tail.simdEulerAngles.z) >= 0.12 && paws.map(\.simdPosition) == homes,
                     "The tail must still wag after the first cycle without moving the desk")
        scene.setInputGuardWag(false)
        try! await Task.sleep(for: .milliseconds(100))
        precondition(tail.simdEulerAngles == .zero, "Leaving the guard must stop the repeating wag")
        precondition(scene.setInputGuardWag(true))
        scene.setRenderingVisible(false)
        try! await Task.sleep(for: .milliseconds(100))
        precondition(tail.simdEulerAngles == .zero && !scene.setInputGuardWag(true), "A hidden pet must not keep wagging")
        scene.setRenderingVisible(true)
        print("PASS: one-shot and repeating 3D tail wag, stationary desk, stop and hide cancellation")

        @MainActor func contact(on code: Int) -> (capDown: Bool, pawOn: Bool) {
            let cap = key(code)
            let capDown = cap.simdPosition.y < restY - 0.025
            let pawOn = paws.contains { paw in
                let position = paw.simdPosition
                let bottom = Float(paw.boundingBox.min.y) * paw.simdScale.y + position.y
                return abs(position.x - cap.simdPosition.x) < 0.005
                    && abs(position.z - cap.simdPosition.z) < 0.005
                    && abs(bottom - cap.simdPosition.y - 0.030) < 0.005
            }
            return (capDown, pawOn)
        }
        // The strike is driven by a 60 Hz timer; under load the paw can arrive a few frames late,
        // so poll the hold window briefly before judging.
        @MainActor func checkContact(on code: Int) async {
            var state = contact(on: code)
            for _ in 0..<12 where !(state.capDown && state.pawOn) {
                try! await Task.sleep(for: .milliseconds(10))
                state = contact(on: code)
            }
            precondition(state.capDown, "The matching cap must move down")
            precondition(state.pawOn, "The paw must contact that cap, not a generic tapping spot")
        }

        @MainActor func press(_ code: Int, type: CGEventType = .keyDown, flags: CGEventFlags = [], secure: Bool = false) {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: UInt16(code), keyDown: true)!
            event.flags = flags
            if let position = TypingActivityMonitor.physicalKey(for: type, event: event, secure: secure) {
                scene.reactToTyping(keyCode: position, restoring: .type)
            }
        }

        press(kVK_ANSI_Q, secure: true)
        press(kVK_ANSI_Q, type: .keyUp)
        press(kVK_F19) // Outside the rendered ANSI keyboard.
        press(kVK_Shift, type: .flagsChanged, flags: CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x04))
        try! await Task.sleep(for: .milliseconds(110))
        precondition(caps.allSatisfy { $0.simdPosition.y == restY } && paws.map(\.simdPosition) == homes)

        // Overlapping keys on different parts of the board must move distinct caps and paws.
        press(kVK_ANSI_A)
        try! await Task.sleep(for: .milliseconds(32))
        press(kVK_Return)
        try! await Task.sleep(for: .milliseconds(102))
        await checkContact(on: kVK_ANSI_A)
        await checkContact(on: kVK_Return)
        precondition(key(kVK_ANSI_Q).simdPosition.y == restY, "Adjacent, untouched caps must not move")
        try! await Task.sleep(for: .milliseconds(340))
        precondition(caps.allSatisfy { $0.simdPosition.y == restY } && paws.map(\.simdPosition) == homes)

        // The strike callback (key click sound) fires once per visible strike, never per autorepeat.
        var strikes = 0
        var lastStrikeKey: UInt16?
        scene.onCompanionStrike = { key in strikes += 1; lastStrikeKey = key }
        press(kVK_ANSI_A)
        try! await Task.sleep(for: .milliseconds(40))
        press(kVK_ANSI_A)  // autorepeat while the same cap is still moving
        try! await Task.sleep(for: .milliseconds(400))
        press(kVK_Return)
        try! await Task.sleep(for: .milliseconds(40))
        precondition(strikes == 2 && lastStrikeKey == UInt16(kVK_Return),
                     "Click sounds fire once per strike, never per autorepeat")
        scene.onCompanionStrike = nil

        press(kVK_RightShift, type: .flagsChanged, flags: CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x04))
        try! await Task.sleep(for: .milliseconds(106))
        await checkContact(on: kVK_RightShift)
        precondition(key(kVK_Shift).simdPosition.y == restY)
        scene.stopTypingReaction()
        precondition(caps.allSatisfy { $0.simdPosition.y == restY } && paws.map(\.simdPosition) == homes)

        // Held keys can repeat faster than the reach animation. They still reach the cap.
        for _ in 0..<5 {
            press(kVK_Space)
            try! await Task.sleep(for: .milliseconds(22))
        }
        await checkContact(on: kVK_Space)
        scene.setRenderingVisible(false)
        press(kVK_ANSI_A)
        precondition(live.isHidden && key(kVK_Space).simdPosition.y == restY && paws.map(\.simdPosition) == homes)
        scene.setRenderingVisible(true)
        scene.playAnimation(for: .sleep)
        press(kVK_Return)
        try! await Task.sleep(for: .milliseconds(110))
        precondition(!live.isHidden && key(kVK_Return).simdPosition.y == restY)
        scene.playAnimation(for: .chat)
        precondition(!live.isHidden && scene.petNode.isHidden, "The chat pose must keep the live 3D cat (WeChat typing)")

        // The desk is handed to the host on its own, so it can stay where the cat left it.
        var parkedDesk: NSImage?
        var deskReturns = 0
        scene.onDeskParked = { parkedDesk = $0 }
        scene.onDeskReturned = { deskReturns += 1 }

        // Sprite actions (drag, spin…) keep the live cat on screen but step its desk away.
        scene.playAnimation(for: .drag)
        precondition(!live.isHidden && scene.petNode.isHidden && key(kVK_ANSI_A).isHidden
                     && root.childNode(withName: "mouse", recursively: false)!.isHidden,
                     "Special sprite actions must hide the keyboard and mouse and keep the live cat")
        precondition(root.childNodes.filter { $0.geometry != nil && !$0.isHidden }.isEmpty,
                     "No keycap, board, mouse or paw may stay behind when the desk leaves")
        guard let parkedDesk, let parked = NSBitmapImageRep(data: parkedDesk.tiffRepresentation!) else {
            preconditionFailure("Leaving the desk must hand the parked desk to the host")
        }
        precondition(abs(CGFloat(parked.pixelsWide) / CGFloat(parked.pixelsHigh)
                         - live.bounds.width / live.bounds.height) < 0.02,
                     "The parked desk must match the pet view")
        func opaqueSample(from start: Int, to end: Int) -> Int {
            stride(from: start, to: end, by: 4).reduce(0) { total, y in
                total + stride(from: 0, to: parked.pixelsWide, by: 4).reduce(0) { count, x in
                    count + ((parked.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 ? 1 : 0)
                }
            }
        }
        // NSBitmapImageRep rows start at the top; the desk sits in the lower part of the view.
        let topHalf = opaqueSample(from: 0, to: parked.pixelsHigh / 2)
        let bottomHalf = opaqueSample(from: parked.pixelsHigh / 2, to: parked.pixelsHigh)
        precondition(bottomHalf > 0 && topHalf == 0,
                     "The parked desk must hold the keyboard and mouse but not the cat")

        // While the pointer holds the cat, nothing takes it back to its desk: an app switch or a
        // stray pose change must not bring the keyboard along.
        scene.setHeld(true)
        scene.playAnimation(for: .drag)
        scene.playAnimation(for: .idle)
        precondition(key(kVK_ANSI_A).isHidden && root.childNode(withName: "mouse", recursively: false)!.isHidden,
                     "A held cat must stay off its desk")

        // KuroCat's scruff lift: a dragged cat hangs from the back of its neck with its limbs and
        // tail out, swings behind the pointer and is back in its seat when released.
        scene.setScruffed(true)
        try! await Task.sleep(for: .milliseconds(350))
        precondition(cat.simdScale.y > 1.05 && !paws[0].isHidden && tail.simdEulerAngles.z < -1.2
                     && root.childNodes.filter { $0.geometry != nil && !$0.isHidden }.count == 4,
                     "A dragged cat must hang by the scruff: stretched, paws out, tail down")
        for _ in 0..<20 {
            scene.scruffDrag(velocity: CGPoint(x: 900, y: 0))
            try! await Task.sleep(for: .milliseconds(16))
        }
        precondition(abs(cat.simdEulerAngles.z) > 0.05, "The hanging cat must swing behind the pointer")
        scene.setScruffed(false)
        precondition(cat.simdScale == SIMD3<Float>(repeating: 1) && tail.simdEulerAngles == .zero && paws[0].isHidden,
                     "Releasing the cat must put it back in its seat")

        // Dropped away from the desk, the cat sits without its keyboard until it comes home.
        scene.setAwayFromDesk(true)
        scene.playAnimation(for: .idle)
        precondition(scene.isAwayFromDesk && key(kVK_ANSI_A).isHidden && deskReturns == 0,
                     "A cat dropped away from its desk must sit without the keyboard")
        scene.setAwayFromDesk(false)
        precondition(!key(kVK_ANSI_A).isHidden && deskReturns == 1, "Coming home must bring the keyboard back")
        press(kVK_Return)
        precondition(deskReturns > 0, "Coming back to the desk must return the parked copy")
        try! await Task.sleep(for: .milliseconds(120))
        precondition(!live.isHidden && scene.petNode.isHidden && !key(kVK_ANSI_A).isHidden,
                     "Typing must bring the live cat back to its keyboard instead of a frozen sprite")
        precondition(key(kVK_Return).simdPosition.y < restY, "The real key must press after returning to the desk")
        try! await Task.sleep(for: .milliseconds(340))
        precondition(caps.allSatisfy { $0.simdPosition.y == restY }, "The caps must settle after the return")
        scene.playAnimation(for: .idle)
        precondition(!live.isHidden && scene.petNode.isHidden)

        // KuroCat's floating key bubble: the pressed cap's legend pops up above it, drawn over the
        // paws, and fades once the key is released (or after 1.2 s of holding).
        press(kVK_ANSI_A)
        let bubble = root.childNode(withName: "bubble", recursively: false)
        precondition(bubble != nil, "A strike must spawn the key's bubble")
        precondition(bubble!.simdPosition.z > key(kVK_ANSI_A).simdPosition.z + 0.5,
                     "The bubble must sit in front of the paws, never clipped by them")
        try! await Task.sleep(for: .milliseconds(700))
        precondition(root.childNode(withName: "bubble", recursively: false) != nil, "A held key keeps its bubble")
        scene.releaseTyping(keyCode: UInt16(kVK_ANSI_A))
        try! await Task.sleep(for: .milliseconds(600))
        precondition(root.childNode(withName: "bubble", recursively: false) == nil, "Releasing the key must fade the bubble")
        press(kVK_ANSI_S)
        try! await Task.sleep(for: .milliseconds(1300))
        precondition(root.childNode(withName: "bubble", recursively: false) == nil, "A bubble never outlives 1.2 s")

        // The sprite's spin is mirrored onto the live cat; once it ends the cat sits back at its desk.
        let catNode = root.childNode(withName: "cat", recursively: false)!
        scene.playAnimation(for: .spin)
        try! await Task.sleep(for: .milliseconds(250))
        precondition(key(kVK_ANSI_A).isHidden && catNode.simdOrientation.angle > 1,
                     "A sprite spin must turn the live cat away from its desk")
        try! await Task.sleep(for: .milliseconds(900))
        precondition(!key(kVK_ANSI_A).isHidden && catNode.simdOrientation.angle < 0.01,
                     "The cat must be back at its desk, unrotated, once the spin ends")
        panel.setContentSize(NSSize(width: 128, height: 128))
        precondition(live.frame.size == view.bounds.size)
        print("PASS: native 3D transparency, ANSI key placement, overlapping strokes, modifier side, autorepeat, secure-input rejection, rest, sleep, hide and resize")

        // KuroCat self-heals a dead tap. The watch must outlive a refused tap, stay single across
        // repeated starts, and be released when the feature is switched off.
        let monitor = TypingActivityMonitor()
        monitor.start { _ in }
        precondition(monitor.isWatchdogRunning, "A refused tap must not end the watchdog")
        monitor.start { _ in }
        monitor.stop()
        precondition(!monitor.isWatchdogRunning, "Turning the feature off must release the watchdog")
        print("PASS: typing watchdog survives a refused tap, does not stack and stops with the feature")

        guard scene.supportsPointerCompanion,
              let mouse = root.childNode(withName: "mouse", recursively: false),
              let left = mouse.childNode(withName: "mouse-left", recursively: false),
              let right = mouse.childNode(withName: "mouse-right", recursively: false),
              let wheel = mouse.childNode(withName: "mouse-wheel", recursively: false) else {
            preconditionFailure("The live pack must include the mouse and its moving parts")
        }
        let mouseHome = mouse.simdPosition
        let screen = NSRect(x: -1800, y: 400, width: 1600, height: 1000)
        precondition(MouseActivityMonitor.normalizedPosition(NSPoint(x: -1400, y: 1150), in: screen) == CGPoint(x: 0.25, y: 0.25))
        precondition(MouseActivityMonitor.normalizedPosition(.zero, in: .zero) == nil)
        precondition(MouseActivityMonitor.normalizedPosition(.zero, in: screen) == CGPoint(x: 1, y: 1))

        @MainActor func pointer(_ type: NSEvent.EventType, at point: CGPoint) {
            let event = NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
            guard let action = MouseActivityMonitor.action(for: event) else { return }
            scene.reactToPointer(at: point, action: action)
        }

        pointer(.mouseMoved, at: CGPoint(x: 0, y: 0))
        try! await Task.sleep(for: .milliseconds(250))
        let upperLeft = mouse.simdPosition
        precondition(upperLeft.x < mouseHome.x - 0.10 && upperLeft.z < mouseHome.z - 0.11)
        let touch = mouse.simdConvertPosition([0, 0.105, -0.04], to: nil)
        precondition(abs(paws[0].simdPosition.x - touch.x) < 0.018 && abs(paws[0].simdPosition.z - touch.z) < 0.018,
                     "The paw must follow the moving device, not just play a pose")
        pointer(.mouseMoved, at: CGPoint(x: 1, y: 1))
        try! await Task.sleep(for: .milliseconds(215))
        precondition(mouse.simdPosition.x > upperLeft.x + 0.20 && mouse.simdPosition.z > upperLeft.z + 0.22)
        press(kVK_ANSI_A)
        try! await Task.sleep(for: .milliseconds(105))
        await checkContact(on: kVK_ANSI_A)
        precondition(abs(paws[1].simdPosition.x - key(kVK_ANSI_A).simdPosition.x) < 0.005)
        scene.stopTypingReaction()
        precondition(mouse.simdPosition.x > mouseHome.x + 0.10, "Disabling typing must not stop the mouse")

        pointer(.leftMouseDown, at: CGPoint(x: 0.5, y: 0.5))
        try! await Task.sleep(for: .milliseconds(90))
        precondition(!left.isHidden && right.isHidden && mouse.simdScale.y < 1.18)
        try! await Task.sleep(for: .milliseconds(170))
        pointer(.rightMouseDown, at: CGPoint(x: 0.5, y: 0.5))
        try! await Task.sleep(for: .milliseconds(85))
        precondition(left.isHidden && !right.isHidden)

        @MainActor func scroll(_ delta: Int32) {
            let raw = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)!
            let event = NSEvent(cgEvent: raw)!
            let action = MouseActivityMonitor.action(for: event)
            precondition(action == .scroll(up: delta > 0))
            scene.reactToPointer(at: CGPoint(x: 0.5, y: 0.5), action: action!)
        }
        scroll(8)
        try! await Task.sleep(for: .milliseconds(100))
        let upAngle = wheel.simdEulerAngles.x
        precondition(upAngle < -0.4)
        scroll(-8)
        try! await Task.sleep(for: .milliseconds(100))
        precondition(wheel.simdEulerAngles.x > upAngle + 0.4)
        try! await Task.sleep(for: .seconds(1.05))
        precondition(mouse.simdPosition == mouseHome && left.isHidden && right.isHidden && paws.map(\.simdPosition) == homes)

        let middle = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center)!
        middle.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        precondition(MouseActivityMonitor.action(for: NSEvent(cgEvent: middle)!) == .wheelClick)
        let angleBeforeClick = wheel.simdEulerAngles.x
        scene.reactToPointer(at: CGPoint(x: 0.5, y: 0.5), action: .wheelClick)
        try! await Task.sleep(for: .milliseconds(90))
        precondition(wheel.childNodes.first?.geometry?.firstMaterial?.emission.contents as? NSColor == NSColor.systemOrange)
        precondition(wheel.simdEulerAngles.x == angleBeforeClick && left.isHidden && right.isHidden)
        scene.stopPointerReaction()

        pointer(.leftMouseDown, at: CGPoint(x: 0, y: 0))
        scene.setRenderingVisible(false)
        pointer(.rightMouseDown, at: CGPoint(x: 1, y: 1))
        try! await Task.sleep(for: .milliseconds(90))
        precondition(live.isHidden && mouse.simdPosition == mouseHome && left.isHidden && right.isHidden)
        scene.setRenderingVisible(true)
        scene.playAnimation(for: .sleep)
        pointer(.mouseMoved, at: CGPoint(x: 1, y: 1))
        try! await Task.sleep(for: .milliseconds(90))
        precondition(!live.isHidden && mouse.simdPosition == mouseHome)
        scene.playAnimation(for: .idle)
        // KuroCat extras: password eyes, head-pat purr and trackpad swipe lean.
        let eyes = (0...1).map { catNode.childNode(withName: "eye\($0)", recursively: false)! }
        let lids = (0...1).map { catNode.childNode(withName: "lid\($0)", recursively: false)! }
        precondition(eyes.allSatisfy { !$0.isHidden } && lids.allSatisfy { $0.isHidden })
        scene.setSecureInputCoveringEyes(true)
        precondition(eyes.allSatisfy { $0.isHidden } && lids.allSatisfy { !$0.isHidden }, "Secure input must close the eyes")
        scene.playAnimation(for: .sleep)
        scene.setSecureInputCoveringEyes(false)
        scene.playAnimation(for: .idle)
        precondition(eyes.allSatisfy { !$0.isHidden }, "Waking without secure input must reopen the eyes")
        scene.setSecureInputCoveringEyes(true)
        precondition(eyes.allSatisfy { $0.isHidden }, "Secure input while awake must cover the eyes again")
        scene.setSecureInputCoveringEyes(false)

        let restScale = catNode.simdScale
        let restX = catNode.simdPosition.x
        precondition(!scene.patLiveSiameseHead(at: CGPoint(x: 48, y: 10), size: view.bounds.size), "A chest click is not a head pat")
        precondition(scene.patLiveSiameseHead(at: CGPoint(x: 48, y: 80), size: view.bounds.size), "A head click must purr")
        try! await Task.sleep(for: .milliseconds(150))
        precondition(catNode.simdScale != restScale, "The purr must pulse the cat")
        try! await Task.sleep(for: .milliseconds(1500))
        precondition(catNode.simdScale == restScale && catNode.simdPosition.x == restX, "The purr must settle back")
        scene.reactToPointer(at: .zero, action: .swipe(rightward: true))
        try! await Task.sleep(for: .milliseconds(120))
        precondition(catNode.simdPosition.x != restX, "A swipe must lean the cat")
        try! await Task.sleep(for: .milliseconds(600))
        precondition(catNode.simdPosition.x == restX, "The lean must settle back")
        print("PASS: secure-input eyes, head-pat purr and trackpad swipe lean")

        // Every bundled coat mounts the same rig and bakes its own fur colors.
        func bodyColors(in sceneRoot: SCNNode) -> Data {
            sceneRoot.childNode(withName: "cat", recursively: false)!
                .childNode(withName: "body", recursively: false)!.geometry!.sources(for: .color).first!.data
        }
        let siameseColors = bodyColors(in: root)
        for packID in SpritePackLoader.catPackCoats.keys.sorted() where packID != "CatSiamese" {
            let pack = SpritePackLoader.bundledSpritePackDirectory(named: packID)!
            scene.loadSpritePack(from: pack)
            try! await Task.sleep(for: .milliseconds(160))
            guard let swapped = view.subviews.compactMap({ $0 as? SCNView }).first,
                  let swappedScene = swapped.scene else { preconditionFailure("\(packID) must mount the live view") }
            precondition(swappedScene.rootNode.childNode(withName: "cat", recursively: false)?
                .childNode(withName: "eye0", recursively: false) != nil, "Every coat keeps the shared rig")
            precondition(bodyColors(in: swappedScene.rootNode) != siameseColors, "\(packID) must bake its own colors")
            press(kVK_ANSI_A)
            try! await Task.sleep(for: .milliseconds(120))
            precondition(swappedScene.rootNode.childNode(withName: "key-0", recursively: false)?.simdPosition.y ?? 0 < restY,
                         "Typing must keep working in every coat")
        }
        scene.loadSpritePack(from: SpritePackLoader.bundledSpritePackDirectory(named: "CatSiamese")!)
        try! await Task.sleep(for: .milliseconds(160))
        print("PASS: all six coat packs mount the shared rig, bake distinct colors and keep typing")
        pointer(.mouseMoved, at: CGPoint(x: 1, y: 1))
        scene.loadSpritePack(from: nil)
        precondition(live.superview == nil && !scene.petNode.isHidden && !scene.supportsPointerCompanion,
                     "Switching packs must remove the live renderer")
        print("PASS: mouse follows both axes with paw contact, exact keyboard, left/right/middle clicks, bidirectional wheel, sleep/hide/reset and sprite fallback")

    }
}
