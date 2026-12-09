import AppKit
import Carbon
import ChatUI
import Localization
import ObjectiveC
import Persistence
import RenderEngine
import SpriteKit
import QuartzCore

@MainActor
public final class PetWindowController: NSWindowController {
    let petScene: PetScene
    let stateMachine: PetAnimationStateMachine
    let petID: UUID

    private let configManager: ConfigManager
    private let chatController: ChatWindowController
    private(set) var petMood: PetMood
    private let moodDidChange: @MainActor () -> Void
    private var petIdentity: PetIdentity
    private var currentMoodLevelValue: PetMood.MoodLevel
    private var currentHappinessValue: Int
    private var dragStartMouseLocation: CGPoint?
    private var clickStartLocation: CGPoint?
    private var spaceSoundFlip = false
    private var dragStartWindowOrigin: CGPoint?
    private var hasDragged = false
    private var recentDragPositions: [(point: NSPoint, time: TimeInterval)] = []
    private var bubbleWindow: NSWindow?
    /// Snapshot of the desk, kept in place while the cat walks off without it.
    private var parkedDeskWindow: NSWindow?
    private var occlusionObserver: NSObjectProtocol?
    private var bubbleDismissWorkItem: DispatchWorkItem?
    private var bubblePresentationGeneration: UInt = 0
    private var singleClickWorkItem: DispatchWorkItem?
    private var isDoubleClickPending = false
    private var lastHoverReactionAt: Date = .distantPast
    private var dragLongPressWorkItem: DispatchWorkItem?
    private var ambientBubbleTimer: Timer?
    private var behaviorEngine: BehaviorEngine!
    private(set) var isExecutingBehavior = false
    private var currentTrackingTarget: (@MainActor @Sendable () -> NSPoint?)?
    private var debugMoveTimer: Timer?
    private var movementTimer: Timer?
    private var pendingMovementStartTask: Task<Void, Never>?
    private var cursorReactionTask: Task<Void, Never>?
    private var movementSession = MovementSessionTracker()
    private var wantsPetVisible = false
    private var visibilityGeneration: UInt = 0
    private var otherPetPositionsProvider: (() -> [NSPoint])?
    private var desktopBehaviorActive = false
    private var animationStateSnapshot: AnimationState = .idle
    private var lastRecordedState: String?
    private var animationLockUntil: Date = .distantPast
    var behaviorWeightMultipliers: [String: Double] = [:]
    var windowDetector: (() -> [CGRect])?
    var soundManager: SoundManager?
    var onMoodChange: ((String, String, Int, Int, String) -> Void)?
    var onBehaviorChange: ((String, String, String) -> Void)?
    var onPetClick: ((String, String, String) -> Void)?
    /// Opens the hotkey quick-chat bar preselected to this pet, instead of
    /// the full chat window.
    var onQuickChatRequested: ((UUID) -> Void)?
    var onCareRequested: ((CareAction) -> Void)?
    var onAppearanceChanged: (() -> Void)?
    private var bubbleTexts: [String] {
        loadBubbleTexts(key: "bubbleTexts")
    }
    private var doubleClickBubbleTexts: [String] {
        loadBubbleTexts(key: "doubleClickTexts")
    }

    /// 从 sprite pack 的 manifest.json 里加载语言包，fallback 到内置默认
    private func loadBubbleTexts(key: String) -> [String] {
        if let texts = petIdentity.customLanguage?[key], !texts.isEmpty {
            return texts
        }

        if let texts = petScene.loadLanguageTexts(key: key), !texts.isEmpty {
            return texts
        }

        return Self.defaultBubbleTexts[key] ?? ["嗨！"]
    }

    private static let defaultBubbleTexts: [String: [String]] = [
        "bubbleTexts": ["嗨！", "别戳我啦~", "有什么事吗？", "好无聊...", "陪我玩！", "摸摸头~", "嘿嘿 😊"],
        "doubleClickTexts": ["太开心啦！", "好喜欢你！", "嘻嘻~", "我们是好朋友！", "开心到转圈圈~"],
    ]

    /// 获取指定动作的气泡文字（从语言包读取）
    func actionBubbleText(for state: String) -> String? {
        if let texts = petIdentity.customLanguage?[state], !texts.isEmpty {
            return texts.randomElement()
        }

        if let texts = petScene.loadLanguageTexts(key: state), !texts.isEmpty {
            return texts.randomElement()
        }
        return nil
    }

    /// 播放动画并显示对应动作气泡（非 debug 用途）
    func playAnimationWithBubble(_ name: String) {
        guard wantsPetVisible else { return }
        guard let state = ActionComboPlanner.playbackState(for: name) else { return }
        applyAnimation(state)

        // 50% 概率显示动作气泡（避免太频繁）
        if Double.random(in: 0...1) < 0.5,
           let text = actionBubbleText(for: state.rawValue) ?? actionBubbleText(for: name) {
            showBubble(text)
        }
    }

    func setDesktopBehavior(animation: String) {
        guard wantsPetVisible else { return }
        // 取消正在执行的行为，桌面感知优先
        if isExecutingBehavior {
            behaviorEngine.cancelCurrentBehavior()
            isExecutingBehavior = false
        }
        cancelMovementSession()

        transitionToState(animation, activatesDesktopBehavior: true)
    }

    func clearDesktopBehavior() {
        desktopBehaviorActive = false
        applyAnimation(.idle)
    }

    private var acceptsCompanionInput: Bool {
        guard wantsPetVisible, window?.occlusionState.contains(.visible) == true,
              dragStartMouseLocation == nil, !isThinking, canBeInterrupted,
              Date() >= animationLockUntil else { return false }

        switch animationStateSnapshot {
        case .sleep, .nap, .dream, .drag, .walk, .run, .follow:
            return false
        default:
            return true
        }
    }

    func reactToTyping(keyCode: UInt16) {
        guard acceptsCompanionInput else { return }
        petScene.reactToTyping(keyCode: keyCode, restoring: animationStateSnapshot)
    }

    func reactToTypingRelease(keyCode: UInt16) {
        petScene.releaseTyping(keyCode: keyCode)
    }

    func reactToSecureInput(_ active: Bool) {
        petScene.setSecureInputCoveringEyes(active)
    }

    /// KuroCat maps the key to one of several click samples; space alternates two, enter and
    /// backspace keep their own. Packs without these sounds stay silent.
    func playCompanionTypingSound(keyCode: UInt16) {
        let state: String
        switch Int(keyCode) {
        case kVK_Return: state = "typingEnter"
        case kVK_Delete: state = "typingBackspace"
        case kVK_Space:
            spaceSoundFlip.toggle()
            state = spaceSoundFlip ? "typingSpace0" : "typingSpace1"
        default:
            state = "typing" + String(Int(keyCode) % 8)
        }
        soundManager?.playCompanionSound(for: state)
    }

    var hasVisibleMouseCompanion: Bool { wantsPetVisible && petScene.supportsPointerCompanion }

    func reactToPointer(at position: CGPoint, action: PointerCompanionAction) {
        guard hasVisibleMouseCompanion, acceptsCompanionInput else { return }
        petScene.reactToPointer(at: position, action: action)
    }

    /// Hands all window-position ownership to a mini-game before it starts
    /// writing frames directly.
    func claimMovementOwnershipForMiniGame() {
        cancelAutonomousMovement()
    }

    private func cancelAutonomousMovement() {
        behaviorEngine.cancelCurrentBehavior()
        behaviorEngine.stopCursorTracking()
        cursorReactionTask?.cancel()
        cursorReactionTask = nil
        debugMoveTimer?.invalidate()
        debugMoveTimer = nil
        cancelMovementSession()
        currentTrackingTarget = nil
        isExecutingBehavior = false
    }

    var isDesktopBehaviorActive: Bool {
        desktopBehaviorActive
    }

    var animationStateSnapshotForInteraction: AnimationState {
        animationStateSnapshot
    }

    /// Returns whether the pet can be interrupted for a new activity.
    var canBeInterrupted: Bool {
        let nonInterruptibleStates: Set<AnimationState> = [.sleep, .run, .follow]
        if isExecutingBehavior {
            return false
        }
        return !nonInterruptibleStates.contains(animationStateSnapshot)
    }

    var isAvailableForInteraction: Bool {
        !isExecutingBehavior && canBeInterrupted
    }

    var transitionPreparationDelay: TimeInterval {
        switch animationStateSnapshot {
        case .sleep:
            return 2.0
        case .run, .follow:
            return 0.5
        default:
            return 0
        }
    }

    /// Current animation state name (for external checks)
    var currentAnimationState: AnimationState {
        get async { await stateMachine.currentState }
    }

    /// 设置精灵朝向（游戏/行为用）
    func setFacing(_ direction: RenderEngine.HorizontalDirection) {
        petScene.setFacing(direction)
    }

    func setRotation(_ angle: CGFloat) {
        petScene.setRotation(angle)
    }

    func transitionToState(
        _ targetAnimation: String,
        afterDelay: TimeInterval = 0,
        activatesDesktopBehavior: Bool = false
    ) {
        guard let targetState = ActionComboPlanner.playbackState(for: targetAnimation) else {
            return
        }
        if afterDelay <= 0, animationStateSnapshot == targetState {
            desktopBehaviorActive = activatesDesktopBehavior
            return
        }

        Task { @MainActor in
            if afterDelay > 0 {
                try? await Task.sleep(for: .seconds(afterDelay))
                guard wantsPetVisible, !Task.isCancelled else { return }
            }

            if animationStateSnapshot == targetState {
                desktopBehaviorActive = activatesDesktopBehavior
                return
            }

            let currentState = await stateMachine.currentState
            guard wantsPetVisible, !Task.isCancelled else { return }

            if currentState == .sleep {
                applyAnimation(.yawn)
                try? await Task.sleep(for: .seconds(1.2))
                guard wantsPetVisible, !Task.isCancelled else { return }
                applyAnimation(.stretch)
                try? await Task.sleep(for: .seconds(0.8))
                guard wantsPetVisible, !Task.isCancelled else { return }
            } else if currentState == .run || currentState == .follow {
                applyAnimation(.walk)
                try? await Task.sleep(for: .seconds(0.5))
                guard wantsPetVisible, !Task.isCancelled else { return }
            }

            desktopBehaviorActive = activatesDesktopBehavior
            applyAnimation(targetState)
        }
    }

    var isPetVisible: Bool {
        wantsPetVisible
    }

    var currentPetSize: CGFloat {
        CGFloat(petIdentity.size)
    }

    public var windowCenter: NSPoint {
        guard let frame = window?.frame else {
            return NSPoint(x: petIdentity.positionX, y: petIdentity.positionY)
        }
        return NSPoint(x: frame.midX, y: frame.midY)
    }

    public var petName: String {
        petIdentity.name
    }

    var currentSpritePackID: String {
        petIdentity.spritePack
    }

    var currentMoodLevel: PetMood.MoodLevel {
        currentMoodLevelValue
    }

    /// 最近一次同步到主线程的心情数值（0-100），供菜单/状态栏展示。
    var currentHappiness: Int {
        currentHappinessValue
    }

    init(
        petIdentity: PetIdentity,
        configManager: ConfigManager,
        chatController: ChatWindowController,
        moodDidChange: @escaping @MainActor () -> Void = {}
    ) {
        let manifest = SpritePackLoader.loadBundledManifest()
        let behaviorManifest = SpritePackLoader.loadBundledBehaviorManifest()
        let petSize = CGSize(width: petIdentity.size, height: petIdentity.size)
        let behaviorEngine = BehaviorEngine(
            manifest: behaviorManifest,
            screenBounds: { NSScreen.main?.visibleFrame ?? .zero }
        )
        let window = PetWindow(
            contentRect: NSRect(origin: .zero, size: petSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let scene = PetScene(size: petSize, manifest: manifest, usesLiveModel: true)
        let stateMachine = PetAnimationStateMachine(initialState: .idle)
        let petMood = PetMood(happiness: petIdentity.happiness)
        let interactionView = PetInteractionView(frame: NSRect(origin: .zero, size: petSize))

        self.petScene = scene
        self.stateMachine = stateMachine
        self.petID = petIdentity.id
        self.configManager = configManager
        self.chatController = chatController
        self.petMood = petMood
        self.moodDidChange = moodDidChange
        self.petIdentity = petIdentity
        self.currentMoodLevelValue = PetMood.level(for: petIdentity.happiness)
        self.currentHappinessValue = PetMood.clamp(petIdentity.happiness)
        self.behaviorEngine = behaviorEngine
        self.lastRecordedState = self.animationStateSnapshot.rawValue

        super.init(window: window)

        scene.onCompanionStrike = { [weak self] keyCode in
            MainActor.assumeIsolated { self?.playCompanionTypingSound(keyCode: keyCode) }
        }
        scene.onDeskParked = { [weak self] image in
            MainActor.assumeIsolated { self?.parkDesk(image) }
        }
        scene.onDeskReturned = { [weak self] in
            MainActor.assumeIsolated { self?.collectParkedDesk() }
        }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.windowDidChangeOcclusionState() }
        }
        shouldCascadeWindows = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.level = .floating
        window.collectionBehavior = Self.collectionBehavior(for: configManager.config.spaceMode)
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = false
        window.isMovableByWindowBackground = false
        window.setFrameOrigin(
            clampedWindowOrigin(
                CGPoint(x: petIdentity.positionX, y: petIdentity.positionY),
                for: window
            )
        )

        interactionView.controller = self
        interactionView.allowsTransparency = true
        interactionView.ignoresSiblingOrder = true
        interactionView.autoresizingMask = [.width, .height]
        interactionView.presentScene(scene)

        window.contentView = interactionView
        window.alphaValue = 0
        behaviorEngine.onDetectWindows = { [weak self] in
            self?.windowDetector?() ?? []
        }
        behaviorEngine.onRotate = { [weak self] angle in
            self?.setRotation(angle)
        }
        behaviorEngine.onAnimationChange = { [weak self] animationName in
            guard let self, let state = ActionComboPlanner.playbackState(for: animationName) else {
                return
            }
            self.applyAnimation(state, forceState: false)
        }
        updatePetScale(for: petSize)
        applyConfiguredSpritePack()
        self.moodDidChange()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func hidePet() {
        wantsPetVisible = false
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        behaviorEngine.cancelCurrentBehavior()
        behaviorEngine.stopCursorTracking()
        cursorReactionTask?.cancel()
        cursorReactionTask = nil
        debugMoveTimer?.invalidate()
        debugMoveTimer = nil
        cancelMovementSession()
        isExecutingBehavior = false
        isThinking = false
        ambientBubbleTimer?.invalidate()
        ambientBubbleTimer = nil
        singleClickWorkItem?.cancel()
        singleClickWorkItem = nil
        cancelDragLongPressBubble()
        bubbleDismissWorkItem?.cancel()
        bubbleDismissWorkItem = nil
        bubblePresentationGeneration &+= 1
        bubbleWindow?.orderOut(nil)
        collectParkedDesk()
        petScene.setRenderingVisible(false)

        guard let window, window.isVisible else {
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            window.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in
                guard self.visibilityGeneration == generation, !self.wantsPetVisible else {
                    return
                }
                window.orderOut(nil)
            }
        }
    }

    func showPet() {
        guard let window else {
            return
        }
        wantsPetVisible = true
        visibilityGeneration &+= 1

        window.alphaValue = 0
        window.orderFrontRegardless()
        petScene.setRenderingVisible(true)
        applyAnimation(.idle, forceState: false)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            window.animator().alphaValue = 1
        }

        startCursorTrackingIfNeeded()
        startAmbientBubbleTimerIfNeeded()
        setupSpaceChangeObserver(spaceMode: configManager.config.spaceMode)
    }

    func availableSpritePacks() -> [SpritePackInfo] {
        SpritePackLoader.discoverPacks()
    }

    func selectSpritePack(id: String) {
        guard petIdentity.spritePack != id else {
            return
        }

        let packs = availableSpritePacks()
        let selectedDirectory = packs.first(where: { $0.id == id })?.directory
        let resolvedID = id

        petScene.loadSpritePack(from: selectedDirectory)
        reloadSounds(for: selectedDirectory)
        applyAnimation(.idle)
        updatePetScale(for: petScene.size)
        onAppearanceChanged?()

        do {
            try updatePetIdentity { $0.spritePack = resolvedID }
        } catch {
            assertionFailure("Failed to save sprite pack selection: \(error.localizedDescription)")
        }
    }

    func resizePet(to size: CGFloat) {
        guard let window else {
            return
        }

        let newSize = CGSize(width: size, height: size)
        let origin = window.frame.origin
        window.setFrame(NSRect(origin: origin, size: newSize), display: true)
        petScene.size = newSize
        petScene.petNode.position = CGPoint(x: size / 2, y: size / 2)
        updatePetScale(for: newSize)
        petScene.refreshStaticFrame()
        repositionBubble()

        do {
            try updatePetIdentity { $0.size = size }
        } catch {
            assertionFailure("Failed to save pet size: \(error.localizedDescription)")
        }
    }

    func setTrackingTarget(_ target: (@MainActor @Sendable () -> NSPoint?)?) {
        currentTrackingTarget = target
    }

    func setOtherPetPositionsProvider(_ provider: @escaping () -> [NSPoint]) {
        otherPetPositionsProvider = provider
    }

    fileprivate func handleMouseDown(with event: NSEvent) {
        guard let window else {
            return
        }

        clickStartLocation = event.locationInWindow
        let shouldStartDragAnimation = ClickGesturePlanner.shouldStartDragAnimation(clickCount: event.clickCount)
        if shouldStartDragAnimation {
            isDoubleClickPending = false
        } else {
            isDoubleClickPending = true
            singleClickWorkItem?.cancel()
            singleClickWorkItem = nil
        }
        cancelAutonomousMovement()
        petScene.stopTypingReaction()
        petScene.stopPointerReaction()
        // Always resume rendering on any click so that paused SKAction processing wakes up
        // and the upcoming drag/react animation can actually play.
        petScene.resumeRendering()
        dragStartMouseLocation = NSEvent.mouseLocation
        dragStartWindowOrigin = window.frame.origin
        hasDragged = false
        recentDragPositions = []
        scheduleDragLongPressBubble()
        petScene.setHeld(true)

        guard shouldStartDragAnimation else {
            return
        }

        // 双击连招播放期间不触发 drag_start，否则 applyAnimation 的 removeAction 会打断正在播放的 combo。
        guard Date() >= animationLockUntil else {
            return
        }

        // Park the desk and take the cat off it before the first drag event, so the keyboard never
        // rides along for the first frames while the state machine is still answering.
        applyAnimation(.drag, forceState: false)
        Task {
            _ = await stateMachine.handleTrigger(.custom("drag_start"), mood: await petMood.level)
        }
    }

    fileprivate func handleMouseDragged(with event: NSEvent) {
        guard
            let window,
            let dragStartMouseLocation,
            let dragStartWindowOrigin
        else {
            return
        }

        let currentMouseLocation = NSEvent.mouseLocation
        let deltaX = currentMouseLocation.x - dragStartMouseLocation.x
        let deltaY = currentMouseLocation.y - dragStartMouseLocation.y

        if abs(deltaX) > 1 || abs(deltaY) > 1 {
            hasDragged = true
        }

        window.setFrameOrigin(
            CGPoint(
                x: dragStartWindowOrigin.x + deltaX,
                y: dragStartWindowOrigin.y + deltaY
            )
        )

        petScene.setScruffed(true)
        petScene.scruffDrag(velocity: currentDragVelocity() ?? .zero)

        recentDragPositions.append(
            (point: currentMouseLocation, time: ProcessInfo.processInfo.systemUptime)
        )
        if recentDragPositions.count > 5 {
            recentDragPositions.removeFirst()
        }
    }

    /// 拖动宠物超过 1.2s 还没松手时，冒个「放我下来~」之类的气泡（只触发一次，且仅在拖动中）。
    private func scheduleDragLongPressBubble() {
        cancelDragLongPressBubble()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.hasDragged else { return }
            if let text = L10n.petDragLongTexts.randomElement(), !text.isEmpty, !text.hasPrefix("pet.") {
                self.showBubble(text)
            }
        }
        dragLongPressWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: workItem)
    }

    private func cancelDragLongPressBubble() {
        dragLongPressWorkItem?.cancel()
        dragLongPressWorkItem = nil
    }

    fileprivate func handleMouseUp(with event: NSEvent) {
        let didDrag = hasDragged
        let dragVelocity = didDrag ? currentDragVelocity() : nil
        // NSEvent 只在事件分发期间有效，跨 Task 读取前先把需要的值取出来。
        let clickCount = event.clickCount
        let clickLocation = clickStartLocation
        clickStartLocation = nil
        cancelDragLongPressBubble()
        petScene.setHeld(false)
        petScene.setScruffed(false)

        dragStartMouseLocation = nil
        dragStartWindowOrigin = nil
        hasDragged = false
        recentDragPositions = []

        // Explicit strong capture: click/drag handling must finish even if the last
        // external reference goes away mid-click (inner work item stays [weak self]).
        Task { [self] in
            _ = await stateMachine.handleTrigger(.custom("drag_end"), mood: await petMood.level)

            await MainActor.run {
                if didDrag {
                    self.singleClickWorkItem?.cancel()
                    self.singleClickWorkItem = nil

                    guard let dragVelocity, abs(dragVelocity.y) > 50 else {
                        self.applyAnimation(.idle)
                        self.startCursorTrackingIfNeeded()
                        self.persistWindowPosition()
                        self.resolveOverlapAfterDrag()
                        return
                    }

                    // 被用力甩出去时（任一方向），宠物会「吓一跳」再落地回弹。
                    let thrownHard = abs(dragVelocity.x) > 400 || abs(dragVelocity.y) > 400
                    if thrownHard {
                        self.applyAnimation(.surprised, forceState: false)
                        if let text = L10n.petDragThrowTexts.randomElement(), !text.isEmpty, !text.hasPrefix("pet.") {
                            self.showBubble(text)
                        }
                    }

                    self.performBounce(with: dragVelocity) {
                        Task {
                            await self.stateMachine.setState(.idle)
                            self.startCursorTrackingIfNeeded()
                        }
                        self.applyAnimation(.idle, forceState: false)
                        self.persistWindowPosition()
                        self.resolveOverlapAfterDrag()
                    }

                    return
                }

                if clickCount == 2 {
                    let interaction = self.doubleClickInteraction()
                    self.isDoubleClickPending = true
                    self.singleClickWorkItem?.cancel()
                    self.singleClickWorkItem = nil
                    self.onPetClick?(
                        self.petID.uuidString,
                        self.petIdentity.name,
                        "double"
                    )
                    Task {
                        await self.adjustMood(by: 10)
                        await MainActor.run {
                            self.triggerDoubleClickAction(interaction)
                            self.showBubble(interaction.displayText)
                        }
                    }
                    return
                }

                let workItem = DispatchWorkItem { [weak self] in
                    guard let self else {
                        return
                    }
                    guard !self.isDoubleClickPending else {
                        return
                    }

                    self.singleClickWorkItem = nil
                    if let clickLocation,
                       self.petScene.patLiveSiameseHead(at: clickLocation, size: self.petScene.size) {
                        self.soundManager?.playCompanionSound(for: "purr")
                        self.showBubble(L10n.tr("pet.purr_bubble"))
                        return
                    }
                    self.onPetClick?(
                        self.petID.uuidString,
                        self.petIdentity.name,
                        "single"
                    )
                    Task {
                        await self.adjustMood(by: 5)
                        await MainActor.run {
                            self.triggerReact()
                            self.showBubble(self.bubbleText(for: .singleClick))
                        }
                    }
                }

                self.singleClickWorkItem = workItem
                DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: workItem)
            }
        }
    }

    private func triggerReact() {
        Task {
            let currentState = await stateMachine.currentState
            let nextState = await stateMachine.handleTrigger(.userInteract, mood: await petMood.level)
            if let state = nextState {
                await MainActor.run {
                    self.applyAnimation(state, forceState: false)
                    self.updatePetScale(for: self.petScene.size)
                }
            } else if currentState == .react {
                // State machine de-duplicates react→react. Replay the reaction so the click still
                // produces visible feedback after rendering has been woken up by mouseDown.
                await MainActor.run {
                    self.applyAnimation(.react, forceState: false)
                    self.updatePetScale(for: self.petScene.size)
                }
            }
        }
    }

    private func triggerCelebrate() {
        Task {
            if let state = await stateMachine.handleTrigger(.custom("celebrate"), mood: await petMood.level) {
                await self.handleMoodAdjustmentForState(state)
                await MainActor.run {
                    self.applyAnimation(state, forceState: false)
                    self.updatePetScale(for: self.petScene.size)
                }
            }
        }
    }

    private func doubleClickInteraction() -> InteractionTextAction {
        InteractionTextActionResolver.resolveDoubleClickText(bubbleText(for: .doubleClick))
    }

    private func triggerDoubleClickAction(_ interaction: InteractionTextAction) {
        let state = interaction.state
        let hasCombo = ActionComboPlanner.plan(for: state) != nil
        Task { await stateMachine.forceState(state) }

        if hasCombo {
            executeActionCombo(state, count: interaction.count, forceState: false)
        } else {
            applyAnimation(state, forceState: false)
        }
        updatePetScale(for: petScene.size)
    }

    // MARK: - Context menu (right-click)

    /// 右键宠物时弹出互动菜单：喂食 / 玩耍 / 摸摸头 / 聊天。
    fileprivate func presentContextMenu(with event: NSEvent) {
        guard wantsPetVisible, let view = window?.contentView else { return }
        cancelAutonomousMovement()
        petScene.resumeRendering()

        let menu = NSMenu()
        menu.autoenablesItems = false

        // SF Symbol images keep the context menu visually consistent with the
        // status bar menu and the pet home's care tiles (same symbol set).
        menu.addItem(makeContextItem(title: L10n.tr("home.title"), symbol: "house.fill",
                                     action: #selector(PetMenuTarget.home), represented: PetMenuTarget.Action.home))
        menu.addItem(.separator())
        menu.addItem(makeContextItem(title: L10n.menuFeedPet, symbol: "carrot.fill",
                                     action: #selector(PetMenuTarget.feed), represented: PetMenuTarget.Action.feed))
        menu.addItem(makeContextItem(title: L10n.menuPlayWithPet, symbol: "tennisball.fill",
                                     action: #selector(PetMenuTarget.play), represented: PetMenuTarget.Action.play))
        menu.addItem(makeContextItem(title: L10n.menuPatPet, symbol: "hand.raised.fingers.spread.fill",
                                     action: #selector(PetMenuTarget.pat), represented: PetMenuTarget.Action.pat))
        menu.addItem(makeContextItem(title: L10n.tr("home.action.rest"), symbol: "moon.zzz.fill",
                                     action: #selector(PetMenuTarget.rest), represented: PetMenuTarget.Action.rest))
        menu.addItem(.separator())

        let moodTitle = "\(L10n.menuPetMood): \(currentMoodLevelValue.emoji) \(currentHappinessValue)"
        let moodItem = NSMenuItem(title: moodTitle, action: nil, keyEquivalent: "")
        moodItem.image = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil)
        moodItem.isEnabled = false
        menu.addItem(moodItem)
        menu.addItem(.separator())

        menu.addItem(makeContextItem(title: L10n.menuChat, symbol: "bubble.left",
                                     action: #selector(PetMenuTarget.chat), represented: PetMenuTarget.Action.chat))

        let target = PetMenuTarget { [weak self] action in
            self?.handleContextMenuAction(action)
        }
        for item in menu.items where item.representedObject is PetMenuTarget.Action {
            item.target = target
        }
        // NSMenu 不持有 target，需让 menu 持有一段时间直到回调完成
        objc_setAssociatedObject(menu, &PetMenuTarget.associatedKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    private func makeContextItem(title: String, symbol: String, action: Selector, represented: PetMenuTarget.Action) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.representedObject = represented
        return item
    }

    private func handleContextMenuAction(_ action: PetMenuTarget.Action) {
        switch action {
        case .feed: onCareRequested?(.feed)
        case .play: onCareRequested?(.play)
        case .pat: onCareRequested?(.pat)
        case .rest: onCareRequested?(.rest)
        case .home: chatController.showCompanionHome(forPetId: petID)
        case .chat: onQuickChatRequested?(petID)
        }
    }

    func showCareReaction(_ action: CareAction) {
        guard wantsPetVisible else { return }
        cancelAutonomousMovement()
        desktopBehaviorActive = false
        petScene.resumeRendering()
        executeAIAction(action.animation)
        showBubble(L10n.tr("home.response.\(action.rawValue)"))
    }

    @discardableResult
    func setInputGuardWag(_ active: Bool) -> Bool {
        if active && (!isPetVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) { return false }
        return petScene.setInputGuardWag(active)
    }

    // MARK: - Hover reaction

    fileprivate func handleMouseEntered() {
        guard wantsPetVisible else { return }

        // 冷却 + 概率，避免来回扫过就一直触发
        let cooldown: TimeInterval = 8
        guard Date().timeIntervalSince(lastHoverReactionAt) >= cooldown else { return }
        guard Double.random(in: 0...1) < 0.75 else { return }

        // 双击连招播放期间 / 自治行为执行期间不要打断（与 handleMouseDown 的防护一致）
        guard Date() >= animationLockUntil, !isExecutingBehavior else { return }
        lastHoverReactionAt = Date()

        petScene.resumeRendering()
        let animation: AnimationState = [.tailWag, .blink, .surprised].randomElement() ?? .tailWag
        applyAnimation(animation, forceState: false)

        if Double.random(in: 0...1) < 0.6 {
            let text = L10n.petHoverTexts.randomElement() ?? ""
            if !text.isEmpty, !text.hasPrefix("pet.") {
                showBubble(text)
            }
        }
    }

    fileprivate func handleMouseExited() {
        // 目前无需在移出时做任何事；保留此钩子以便将来加「目光追随/恢复 idle」。
    }

    // MARK: - Ambient self-talk

    /// 启动「自言自语」环境计时器：长时间没人理会时，宠物会按心情冒泡。
    func startAmbientBubbleTimerIfNeeded() {
        guard ambientBubbleTimer == nil else { return }
        scheduleAmbientBubble()
    }

    private func scheduleAmbientBubble() {
        ambientBubbleTimer?.invalidate()
        // 3–7 分钟随机一次，显得不那么机械
        let interval = TimeInterval.random(in: 180...420)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.wantsPetVisible else { return }
                self.fireAmbientBubble()
                self.scheduleAmbientBubble()
            }
        }
        ambientBubbleTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func fireAmbientBubble() {
        guard wantsPetVisible, !isThinking, !isExecutingBehavior else { return }
        let texts: [String]
        switch currentMoodLevelValue {
        case .happy: texts = L10n.petAmbientHappy
        case .sad: texts = L10n.petAmbientSad
        case .normal: texts = L10n.petAmbientNormal
        }
        // trs 在缺键时会返回 [key] 本身（如 "pet.ambient.happy"），这种占位值不要直接冒泡。
        guard let text = texts.randomElement(), !text.isEmpty, !text.hasPrefix("pet.ambient") else { return }
        showBubble(text, duration: 3.0)
    }

    func handleAnimationTrigger(_ trigger: AnimationTrigger) async {
        guard wantsPetVisible else {
            return
        }
        // Don't process timer triggers while a behavior is executing
        if case .timer = trigger, isExecutingBehavior {
            return
        }

        if case .timer = trigger, desktopBehaviorActive {
            return
        }

        let moodLevel = await petMood.level
        let isTimerTrigger = {
            switch trigger {
            case .timer:
                return true
            default:
                return false
            }
        }()

        if isTimerTrigger {
            let currentState = await stateMachine.currentState
            if currentState == .idle {
                let behaviorName = behaviorEngine.pickIdleBehavior(
                    for: moodLevel.rawValue,
                    weightMultipliers: behaviorWeightMultipliers
                )
                if let mappedState = animationStateForBehavior(behaviorName) {
                    await stateMachine.setState(mappedState)
                    await handleMoodAdjustmentForState(mappedState)
                    applyAnimation(mappedState, forceState: false)

                    if let definition = behaviorEngine.behaviorDefinition(for: behaviorName),
                       isMovementBehavior(definition.type) {
                        behaviorEngine.stopCursorTracking()
                        executeBehaviorMovement(behaviorName)
                    } else if mappedState == .idle {
                        startCursorTrackingIfNeeded()
                    } else {
                        behaviorEngine.stopCursorTracking()
                    }

                    return
                }
            }
        }

        guard let nextState = await stateMachine.handleTrigger(trigger, mood: moodLevel) else {
            return
        }

        await handleMoodAdjustmentForState(nextState)
        applyAnimation(nextState, forceState: false)

        if let behaviorName = behaviorNameForState(nextState),
           let definition = behaviorEngine.behaviorDefinition(for: behaviorName),
           isMovementBehavior(definition.type) {
            executeBehaviorMovement(behaviorName)
            behaviorEngine.stopCursorTracking()
        } else if nextState == .idle {
            startCursorTrackingIfNeeded()
        } else {
            behaviorEngine.stopCursorTracking()
        }
    }

    private func persistWindowPosition() {
        guard let origin = window?.frame.origin else {
            return
        }

        do {
            try updatePetIdentity {
                $0.positionX = origin.x
                $0.positionY = origin.y
            }
        } catch {
            assertionFailure("Failed to save window position: \(error.localizedDescription)")
        }
    }

    private func resolveOverlapAfterDrag() {
        guard let positions = otherPetPositionsProvider?(),
              let window else {
            return
        }

        let myCenter = NSPoint(x: window.frame.midX, y: window.frame.midY)
        let minDistance = window.frame.width * 0.5
        let safeDistance = window.frame.width * 0.7

        for otherCenter in positions {
            let dx = myCenter.x - otherCenter.x
            let dy = myCenter.y - otherCenter.y
            let distance = sqrt(dx * dx + dy * dy)

            if distance < minDistance {
                let angle = distance > 0 ? atan2(dy, dx) : CGFloat.random(in: 0...(.pi * 2))
                let newX = otherCenter.x + cos(angle) * safeDistance - (window.frame.width / 2)
                let newY = otherCenter.y + sin(angle) * safeDistance - (window.frame.height / 2)
                let resolvedOrigin = clampedWindowOrigin(
                    NSPoint(x: newX, y: newY),
                    for: window
                )
                window.setFrameOrigin(resolvedOrigin)
                persistWindowPosition()
                break
            }
        }
    }

    // MARK: - Debug

    func debugPlayAnimation(_ name: String, showDebugBubble: Bool = true) {
        guard let state = ActionComboPlanner.playbackState(for: name) else { return }
        behaviorEngine.cancelCurrentBehavior()
        behaviorEngine.stopCursorTracking()
        applyAnimation(state)

        // Also trigger real movement if this state has a move behavior
        if let behaviorName = behaviorNameForState(state),
           let definition = behaviorEngine.behaviorDefinition(for: behaviorName),
           isMovementBehavior(definition.type) {
            executeBehaviorMovement(behaviorName)
        }

        if showDebugBubble {
            showBubble("🐛 anim: \(name)")
        }
    }

    func debugMoveTest() {
        guard let window else { return }
        debugMoveTimer?.invalidate()
        let start = window.frame.origin
        let target = NSPoint(x: start.x + 150, y: start.y)
        let duration: TimeInterval = 2.0
        let fps = TimeInterval(PetScene.activeFramesPerSecond)
        let startTime = CACurrentMediaTime()

        let timer = Timer(timeInterval: 1.0 / fps, repeats: true) { [weak self, weak window] timer in
            let elapsed = CACurrentMediaTime() - startTime
            let point = MotionFramePlanner.point(
                from: start,
                to: target,
                elapsed: elapsed,
                duration: duration
            )
            let shouldFinish = elapsed >= duration
            if shouldFinish {
                timer.invalidate()
            }
            MainActor.assumeIsolated {
                guard let self, let window else {
                    return
                }

                window.setFrameOrigin(shouldFinish ? target : point)
                self.repositionBubble()

                if shouldFinish {
                    self.debugMoveTimer = nil
                }
            }
        }
        debugMoveTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        showBubble("🔬 moving →")
    }

    func debugExecuteBehavior(_ name: String) {
        guard let definition = behaviorEngine.behaviorDefinition(for: name) else { return }

        // Cancel any in-progress behavior first
        cancelMovementSession()
        behaviorEngine.cancelCurrentBehavior()
        behaviorEngine.stopCursorTracking()
        isExecutingBehavior = false

        if let animName = definition.animation,
           let state = ActionComboPlanner.playbackState(for: animName) {
            applyAnimation(state)
        }

        if isMovementBehavior(definition.type) {
            executeBehaviorMovement(name)
        }
    }

    @discardableResult
    private func beginMovementSession() -> UInt {
        pendingMovementStartTask?.cancel()
        pendingMovementStartTask = nil
        movementTimer?.invalidate()
        movementTimer = nil
        return movementSession.begin()
    }

    private func cancelMovementSession() {
        pendingMovementStartTask?.cancel()
        pendingMovementStartTask = nil
        movementTimer?.invalidate()
        movementTimer = nil
        movementSession.cancel()
    }

    /// 翻跟头期间用 NSWindow 平移制造「在屏幕上翻滚」的视觉效果。每翻 50px，朝向方向，越过 prep 才开始动。
    /// Reduce Motion keeps the pose but forbids the window flying across the screen.
    private var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func windowDidChangeOcclusionState() {
        guard wantsPetVisible, let window else { return }
        petScene.setOnScreen(window.occlusionState.contains(.visible))
    }

    private func startSomersaultRoll(
        travelPoints: Double,
        prepDelay: TimeInterval,
        rollDuration: TimeInterval
    ) {
        guard let window else { return }
        let facingSign: CGFloat = petScene.petNode.xScale < 0 ? -1 : 1
        let totalDistance = CGFloat(travelPoints) * facingSign
        let movementToken = beginMovementSession()

        let startOrigin = window.frame.origin
        var targetX = startOrigin.x + totalDistance
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            let minX = visible.minX
            let maxX = visible.maxX - window.frame.width
            targetX = min(maxX, max(minX, targetX))
        }
        let actualDistance = targetX - startOrigin.x
        guard abs(actualDistance) > 0.5 else { return }

        let fps = TimeInterval(PetScene.activeFramesPerSecond)

        pendingMovementStartTask = Task { @MainActor [weak self, weak window] in
            do {
                try await Task.sleep(for: .seconds(prepDelay))
            } catch {
                return
            }

            guard let self,
                  let window,
                  self.wantsPetVisible,
                  self.movementSession.isCurrent(movementToken) else {
                return
            }
            self.pendingMovementStartTask = nil
            let startTime = CACurrentMediaTime()
            let targetOrigin = NSPoint(x: targetX, y: startOrigin.y)
            let timer = Timer(timeInterval: 1.0 / fps, repeats: true) { [weak self, weak window] timer in
                let elapsed = CACurrentMediaTime() - startTime
                let point = MotionFramePlanner.point(
                    from: startOrigin,
                    to: targetOrigin,
                    elapsed: elapsed,
                    duration: rollDuration
                )
                let shouldFinish = elapsed >= rollDuration
                if shouldFinish {
                    timer.invalidate()
                }

                MainActor.assumeIsolated {
                    guard let self,
                          let window,
                          self.movementSession.isCurrent(movementToken) else {
                        return
                    }

                    window.setFrameOrigin(shouldFinish ? targetOrigin : point)
                    self.repositionBubble()

                    if shouldFinish {
                        self.movementTimer = nil
                        self.persistWindowPosition()
                    }
                }
            }
            self.movementTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func debugListBehaviors() -> [String] {
        Array(behaviorEngine.allBehaviorNames()).sorted()
    }

    func closePet() {
        wantsPetVisible = false
        visibilityGeneration &+= 1
        petScene.setRenderingVisible(false)
        behaviorEngine.cancelCurrentBehavior()
        behaviorEngine.stopCursorTracking()
        cursorReactionTask?.cancel()
        cursorReactionTask = nil
        debugMoveTimer?.invalidate()
        debugMoveTimer = nil
        cancelMovementSession()
        singleClickWorkItem?.cancel()
        singleClickWorkItem = nil
        bubbleDismissWorkItem?.cancel()
        bubbleDismissWorkItem = nil
        bubblePresentationGeneration &+= 1
        bubbleWindow?.close()
        bubbleWindow = nil
        parkedDeskWindow?.close()
        parkedDeskWindow = nil
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        close()
    }

    /// The cat leaves its desk behind instead of carrying it around the screen.
    private func parkDesk(_ image: NSImage) {
        guard wantsPetVisible, let petWindow = window, petWindow.isVisible else { return }
        let parked: NSWindow
        if let existing = parkedDeskWindow {
            parked = existing
        } else {
            parked = NSWindow(contentRect: petWindow.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            parked.backgroundColor = .clear
            parked.isOpaque = false
            parked.hasShadow = false
            parked.level = .floating
            parked.ignoresMouseEvents = true
            parked.isReleasedWhenClosed = false
            let imageView = NSImageView()
            imageView.imageScaling = .scaleAxesIndependently
            parked.contentView = imageView
            parkedDeskWindow = parked
        }
        (parked.contentView as? NSImageView)?.image = image
        parked.collectionBehavior = Self.collectionBehavior(for: configManager.config.spaceMode)
        parked.setFrame(petWindow.frame, display: false)
        parked.orderFrontRegardless()
    }

    private func collectParkedDesk() {
        parkedDeskWindow?.orderOut(nil)
    }

    func showBubble(_ text: String, duration: TimeInterval = 2.0) {
        bubbleDismissWorkItem?.cancel()
        bubbleDismissWorkItem = nil

        guard wantsPetVisible, let petWindow = window else {
            return
        }

        // Don't let random bubbles override thinking state
        if isThinking && text != "..." {
            return
        }

        bubblePresentationGeneration &+= 1
        let presentationGeneration = bubblePresentationGeneration

        let bubbleView = PetBubbleView(text: text)
        let fittingSize = bubbleView.fittingSize
        let bubbleFrame = NSRect(origin: .zero, size: fittingSize)
        let window: NSWindow
        if let existingWindow = bubbleWindow {
            existingWindow.orderOut(nil)
            existingWindow.setContentSize(fittingSize)
            window = existingWindow
        } else {
            let newWindow = NSWindow(
                contentRect: bubbleFrame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            newWindow.backgroundColor = .clear
            newWindow.isOpaque = false
            newWindow.hasShadow = false
            newWindow.level = .floating
            newWindow.ignoresMouseEvents = true
            newWindow.isReleasedWhenClosed = false
            bubbleWindow = newWindow
            window = newWindow
        }

        window.collectionBehavior = Self.collectionBehavior(for: configManager.config.spaceMode)
        bubbleView.frame = bubbleFrame
        bubbleView.autoresizingMask = [.width, .height]
        window.contentView = bubbleView

        positionBubble(window, above: petWindow)
        window.alphaValue = 0
        window.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            window.animator().alphaValue = 1
        }

        let dismissWorkItem = DispatchWorkItem { [weak self, weak window] in
            guard let self, let window else {
                return
            }

            Task { @MainActor in
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    window.animator().alphaValue = 0
                } completionHandler: {
                    Task { @MainActor in
                        guard self.bubblePresentationGeneration == presentationGeneration,
                              self.bubbleWindow === window else {
                            return
                        }
                        window.orderOut(nil)
                        self.bubbleDismissWorkItem = nil
                    }
                }
            }
        }

        bubbleDismissWorkItem = dismissWorkItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: dismissWorkItem)
    }

    func showAIBubble(_ text: String) {
        isThinking = false
        if Date() >= animationLockUntil {
            applyAnimation(.chat)
        }
        let duration = max(3.0, Double(text.count) / 10.0)
        showBubble(text, duration: duration)
    }

    private var isThinking = false

    func showThinkingBubble() {
        isThinking = true
        applyAnimation(.think)
        showBubble("...", duration: 60)  // 长时间不自动消失
    }

    func dismissThinkingBubble() {
        guard isThinking else { return }
        isThinking = false
        bubbleDismissWorkItem?.cancel()
        bubbleDismissWorkItem = nil
        bubblePresentationGeneration &+= 1
        let presentationGeneration = bubblePresentationGeneration
        if let bubbleWindow {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                bubbleWindow.animator().alphaValue = 0
            } completionHandler: { [weak self, weak bubbleWindow] in
                Task { @MainActor in
                    guard let self,
                          self.bubblePresentationGeneration == presentationGeneration,
                          self.bubbleWindow === bubbleWindow else {
                        return
                    }
                    bubbleWindow?.orderOut(nil)
                }
            }
        }
    }

    func executeAIAction(_ action: String, count: Int = 1) {
        guard wantsPetVisible else { return }
        behaviorEngine.cancelCurrentBehavior()
        behaviorEngine.stopCursorTracking()
        cancelMovementSession()

        if let state = ActionComboPlanner.playbackState(for: action),
           ActionComboPlanner.plan(for: state) != nil {
            executeActionCombo(state, count: count)
            return
        }

        if action == AnimationState.somersault.rawValue {
            let flips = max(1, min(count, 8))
            let totalDuration = PetScene.somersaultTotalDuration(count: flips)
            animationLockUntil = Date().addingTimeInterval(totalDuration + 0.15)
            animationStateSnapshot = .somersault
            soundManager?.playSound(for: action)
            recordBehaviorChangeIfNeeded(for: .somersault)
            Task { await stateMachine.forceState(.somersault) }
            if !prefersReducedMotion {
                startSomersaultRoll(
                    travelPoints: Double(flips) * 50,
                    prepDelay: PetScene.somersaultPrepDuration,
                    rollDuration: Double(flips) * PetScene.somersaultPerFlipDuration
                )
            }
            petScene.playSomersault(count: flips)
            return
        }

        if let definition = behaviorEngine.behaviorDefinition(for: action),
           isMovementBehavior(definition.type) {
            if let state = animationStateForBehavior(action) {
                applyAnimation(state)
            }
            executeBehaviorMovement(action)
            return
        }

        if let state = ActionComboPlanner.playbackState(for: action) {
            applyAnimation(state)
        }
    }

    private func executeActionCombo(_ state: AnimationState, count: Int, forceState: Bool = true) {
        let flips = max(1, min(count, 8))
        guard let plan = ActionComboPlanner.plan(for: state, count: flips) else {
            applyAnimation(state)
            return
        }

        cancelMovementSession()
        animationLockUntil = Date().addingTimeInterval(plan.totalDuration + 0.2)
        animationStateSnapshot = state
        for soundState in ActionComboPlanner.soundStateCandidates(for: state) {
            soundManager?.playSound(for: soundState.rawValue)
        }
        recordBehaviorChangeIfNeeded(for: state)
        if forceState {
            Task { await stateMachine.forceState(state) }
        }

        if prefersReducedMotion {
            // Pose only: the combo still plays, the window stays put.
        } else if state == .somersaultCombo,
                  let somersaultIndex = plan.segments.firstIndex(where: { $0.state == .somersault }) {
            let rollSegment = plan.segments[somersaultIndex]
            let prepDelay = plan.segments[..<somersaultIndex].reduce(0) { $0 + $1.duration }
            startSomersaultRoll(
                travelPoints: plan.windowTravelPoints,
                prepDelay: prepDelay,
                rollDuration: rollSegment.duration
            )
        } else if plan.windowTravelPoints > 0 {
            startComboTravel(points: plan.windowTravelPoints, duration: plan.totalDuration)
        }
        petScene.playActionCombo(for: state, count: flips)
    }

    private func startComboTravel(points: Double, duration: TimeInterval) {
        guard let window else { return }
        let movementToken = beginMovementSession()
        let facingSign: CGFloat = petScene.petNode.xScale < 0 ? -1 : 1
        let startOrigin = window.frame.origin
        var targetX = startOrigin.x + CGFloat(points) * facingSign
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            let minX = visible.minX
            let maxX = visible.maxX - window.frame.width
            targetX = min(maxX, max(minX, targetX))
        }

        let targetOrigin = NSPoint(x: targetX, y: startOrigin.y)
        guard abs(targetOrigin.x - startOrigin.x) > 0.5 else { return }

        let travelDuration = max(duration * 0.75, 0.2)
        let fps = TimeInterval(PetScene.activeFramesPerSecond)
        let startTime = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / fps, repeats: true) { [weak self, weak window] timer in
            let elapsed = CACurrentMediaTime() - startTime
            let point = MotionFramePlanner.point(
                from: startOrigin,
                to: targetOrigin,
                elapsed: elapsed,
                duration: travelDuration
            )
            let shouldFinish = elapsed >= travelDuration
            if shouldFinish {
                timer.invalidate()
            }

            MainActor.assumeIsolated {
                guard let self,
                      let window,
                      self.movementSession.isCurrent(movementToken) else {
                    return
                }

                window.setFrameOrigin(shouldFinish ? targetOrigin : point)
                self.repositionBubble()

                if shouldFinish {
                    self.movementTimer = nil
                    self.persistWindowPosition()
                }
            }
        }
        movementTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func collectionBehavior(for spaceMode: String) -> NSWindow.CollectionBehavior {
        switch spaceMode {
        case "singleSpace":
            return [.fullScreenAuxiliary]
        default:
            // "allSpaces" (default): visible on all desktops, same as Dock/menu bar
            return [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
    }

    func setupSpaceChangeObserver(spaceMode: String) {
        // No observer needed — macOS handles both modes natively
    }

    private func repositionBubble() {
        guard let bubbleWindow, bubbleWindow.isVisible, let petWindow = window else {
            return
        }

        positionBubble(bubbleWindow, above: petWindow)
    }

    private func positionBubble(_ bubbleWindow: NSWindow, above petWindow: NSWindow) {
        guard let screen = petWindow.screen ?? bubbleWindow.screen ?? NSScreen.main else {
            return
        }

        let bubbleSize = bubbleWindow.frame.size
        let petFrame = petWindow.frame
        let visibleFrame = screen.visibleFrame
        let bubbleWidth = bubbleSize.width
        let bubbleHeight = bubbleSize.height

        // Bubble sits right above the window (window = cat, no transparent margins)
        let spriteTop = petFrame.maxY + 4
        var bubbleX = petFrame.midX - (bubbleWidth / 2)
        bubbleX = max(visibleFrame.minX, min(bubbleX, visibleFrame.maxX - bubbleWidth))

        var bubbleY = spriteTop
        if bubbleY + bubbleHeight > visibleFrame.maxY {
            bubbleY = petFrame.minY - bubbleHeight - 4
        }
        bubbleY = max(visibleFrame.minY, min(bubbleY, visibleFrame.maxY - bubbleHeight))

        let origin = CGPoint(x: bubbleX, y: bubbleY)
        bubbleWindow.setFrameOrigin(origin)
    }

    private func updatePetScale(for size: CGSize) {
        petScene.petNode.position = CGPoint(x: size.width / 2, y: size.height / 2)
        petScene.petNode.size = size
        petScene.setFacing(petScene.petNode.xScale < 0 ? .left : .right)
        petScene.petNode.yScale = 1
    }

    private func behaviorNameForState(_ state: AnimationState) -> String? {
        if behaviorEngine.behaviorDefinition(for: state.rawValue) != nil {
            return state.rawValue
        }

        switch state {
        case .walk:
            return "walk"
        case .bounce:
            return "bounce"
        case .stretch:
            return "stretch"
        case .yawn:
            return "yawn"
        case .lookAround:
            return "lookAround"
        case .sleep:
            return "sleep"
        default:
            return nil
        }
    }

    @MainActor
    private func currentPetCenter() -> NSPoint {
        windowCenter
    }

    private func animationStateForBehavior(_ behaviorName: String) -> AnimationState? {
        if let comboState = ActionComboPlanner.comboState(for: behaviorName) {
            return comboState
        }

        if let state = AnimationState(rawValue: behaviorName) {
            return state
        }

        switch behaviorName.lowercased() {
        case "walk", "patrol":
            return .walk
        case "circuit":
            return .run
        case "jump":
            return .bounce
        case "sitonwindow", "windowclimb":
            return .walk
        case "chase":
            return .walk
        case "hide":
            return .react
        case "bounce":
            return .bounce
        case "stretch":
            return .stretch
        case "yawn":
            return .yawn
        case "lookaround":
            return .lookAround
        case "sleep":
            return .sleep
        default:
            return nil
        }
    }

    private func isMovementBehavior(_ type: BehaviorType) -> Bool {
        switch type {
        case .move, .jump, .chase, .hide, .windowSit, .windowClimb, .circuit:
            return true
        default:
            return false
        }
    }

    private func executeBehaviorMovement(_ behaviorName: String) {
        guard let window else {
            return
        }

        let movementToken = beginMovementSession()
        behaviorEngine.stopCursorTracking()
        cursorReactionTask?.cancel()
        cursorReactionTask = nil
        isExecutingBehavior = true
        let isJump = behaviorEngine.behaviorDefinition(for: behaviorName)?.type == .jump
        let onMove: @MainActor @Sendable (NSPoint, TimeInterval) -> Void = { [weak self] target, _ in
            guard let self,
                  let window = self.window,
                  self.movementSession.isCurrent(movementToken) else {
                return
            }
            window.setFrameOrigin(target)
            self.repositionBubble()
        }
        let onFlip: @MainActor @Sendable (Bool) -> Void = { [weak self] faceLeft in
            guard let self, self.movementSession.isCurrent(movementToken) else {
                return
            }
            self.petScene.setFacing(faceLeft ? .left : .right)
        }
        let onComplete: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, self.movementSession.isCurrent(movementToken) else {
                return
            }
            self.isExecutingBehavior = false
            self.currentTrackingTarget = nil
            self.persistWindowPosition()

            guard isJump else {
                self.applyAnimation(.idle)
                self.startCursorTrackingIfNeeded()
                return
            }

            self.pendingMovementStartTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(180))
                } catch {
                    return
                }
                guard let self, self.movementSession.isCurrent(movementToken) else {
                    return
                }
                self.pendingMovementStartTask = nil
                self.applyAnimation(.idle)
                self.startCursorTrackingIfNeeded()
            }
        }
        let onLand: (@MainActor @Sendable () -> Void)?
        if isJump {
            onLand = { [weak self] in
                guard let self, self.movementSession.isCurrent(movementToken) else {
                    return
                }
                self.applyAnimation(.bounce)
            }
        } else {
            onLand = nil
        }

        behaviorEngine.executeBehavior(
            behaviorName,
            currentPosition: window.frame.origin,
            petSize: window.frame.width,
            trackingTarget: currentTrackingTarget,
            otherPetPositions: otherPetPositionsProvider,
            onMove: onMove,
            onFlip: onFlip,
            onComplete: onComplete,
            onLand: onLand
        )
    }

    private func startCursorTrackingIfNeeded() {
        guard wantsPetVisible, !isExecutingBehavior else {
            return
        }

        behaviorEngine.startCursorTracking(
            petCenter: { [weak self] in
                self?.currentPetCenter() ?? .zero
            },
            onFlip: { [weak self] faceLeft in
                self?.petScene.setFacing(faceLeft ? .left : .right)
            },
            onReact: { [weak self] in
                guard let self else {
                    return
                }
                self.cursorReactionTask?.cancel()
                self.applyAnimation(.react)
                self.showBubble(self.bubbleText(for: .singleClick))
                self.cursorReactionTask = Task { [weak self] in
                    guard let self else {
                        return
                    }
                    do {
                        try await Task.sleep(for: .seconds(1))
                    } catch {
                        return
                    }
                    self.cursorReactionTask = nil
                    self.applyAnimation(.idle)
                    self.startCursorTrackingIfNeeded()
                }
            }
        )
    }

    private func applyAnimation(_ state: AnimationState, forceState: Bool = true) {
        // The pointer holds the cat: nothing else may re-pose it until it is released.
        guard dragStartMouseLocation == nil || state == .drag else { return }
        let playbackState = ActionComboPlanner.comboState(for: state) ?? state
        if ActionComboPlanner.plan(for: playbackState) != nil {
            executeActionCombo(playbackState, count: 1, forceState: forceState)
            return
        }

        animationStateSnapshot = playbackState
        soundManager?.playSound(for: playbackState.rawValue)
        petScene.playAnimation(for: playbackState)
        recordBehaviorChangeIfNeeded(for: playbackState)
        guard forceState else {
            return
        }
        Task { await stateMachine.forceState(playbackState) }
    }

    private func recordBehaviorChangeIfNeeded(for state: AnimationState) {
        let stateName = state.rawValue
        guard lastRecordedState != stateName else {
            return
        }

        lastRecordedState = stateName
        onBehaviorChange?(petID.uuidString, petIdentity.name, stateName)
    }

    private func applyConfiguredSpritePack() {
        let selectedSpritePack = petIdentity.spritePack
        let selectedDirectory = availableSpritePacks().first(where: { $0.id == selectedSpritePack })?.directory

        if let selectedDirectory {
            petScene.loadSpritePack(from: selectedDirectory)
            reloadSounds(for: selectedDirectory)
            return
        }

        // Fallback: 尝试 PixelCat，再 fallback 到 bundled
        if let fallbackDir = availableSpritePacks().first(where: { $0.id == "PixelCat" })?.directory {
            petScene.loadSpritePack(from: fallbackDir)
            reloadSounds(for: fallbackDir)
        } else {
            petScene.loadSpritePack(from: nil)
            reloadSounds(for: availableSpritePacks().first?.directory)
        }
        do {
            try updatePetIdentity { $0.spritePack = "PixelCat" }
        } catch {
            // ignore
        }
    }

    func reloadCurrentSpritePackSounds() {
        let selectedDirectory = availableSpritePacks().first(where: { $0.id == petIdentity.spritePack })?.directory
        reloadSounds(for: selectedDirectory)
    }

    private func reloadSounds(for packDirectory: URL?) {
        guard let soundManager else {
            return
        }

        let resolvedPackDirectory = packDirectory
            ?? availableSpritePacks().first(where: { $0.id == "PixelCat" })?.directory
            ?? availableSpritePacks().first?.directory
        guard let resolvedPackDirectory else {
            return
        }

        let manifest = (try? SpritePackLoader.loadManifest(from: resolvedPackDirectory))
            ?? SpritePackLoader.loadBundledManifest()
        soundManager.loadSounds(from: resolvedPackDirectory, manifest: manifest)
    }

    private func updatePetIdentity(_ transform: (inout PetIdentity) -> Void) throws {
        // 先从 configManager 读取最新的 petIdentity（避免覆盖其他字段的修改）
        var updatedPet = configManager.config.pets.first(where: { $0.id == petID }) ?? petIdentity
        transform(&updatedPet)

        try configManager.update { config in
            guard let index = config.pets.firstIndex(where: { $0.id == self.petID }) else {
                return
            }

            config.pets[index] = updatedPet
        }

        petIdentity = updatedPet
    }

    func setCustomLanguage(_ language: [String: [String]]?) {
        petIdentity.customLanguage = language
    }

    private func bubbleText(for interaction: BubbleInteraction) -> String {
        switch (interaction, currentMoodLevelValue) {
        case (.doubleClick, _):
            return doubleClickBubbleTexts.randomElement() ?? "!"
        case (.singleClick, .happy):
            return (doubleClickBubbleTexts + bubbleTexts).randomElement() ?? "Hi!"
        case (.singleClick, .normal):
            return bubbleTexts.randomElement() ?? "Hi!"
        case (.singleClick, .sad):
            let quieterTexts = bubbleTexts.filter { !$0.contains("😊") }
            return quieterTexts.randomElement() ?? bubbleTexts.randomElement() ?? "Hi!"
        }
    }

    private func handleMoodAdjustmentForState(_ state: AnimationState) async {
        guard state == .celebrate || state == .joySpinCombo else {
            return
        }

        await adjustMood(by: 3)
    }

    func adjustMood(by delta: Int) async {
        await petMood.adjust(by: delta)
        let happiness = await petMood.happiness
        let moodLevel = await petMood.level

        await MainActor.run {
            self.currentMoodLevelValue = moodLevel
            self.currentHappinessValue = happiness

            do {
                try self.updatePetIdentity { $0.happiness = happiness }
            } catch {
                assertionFailure("Failed to save pet mood: \(error.localizedDescription)")
            }

            self.moodDidChange()
            self.onMoodChange?(
                self.petID.uuidString,
                self.petIdentity.name,
                happiness,
                delta,
                moodLevel.rawValue
            )
        }
    }

    private func currentDragVelocity() -> CGPoint? {
        guard
            let firstSample = recentDragPositions.first,
            let lastSample = recentDragPositions.last
        else {
            return nil
        }

        let timeDelta = lastSample.time - firstSample.time
        guard timeDelta > 0 else {
            return nil
        }

        return CGPoint(
            x: (lastSample.point.x - firstSample.point.x) / timeDelta,
            y: (lastSample.point.y - firstSample.point.y) / timeDelta
        )
    }

    private func performBounce(with velocity: CGPoint, completion: @escaping @MainActor () -> Void) {
        guard let window else {
            completion()
            return
        }

        let baseOrigin = clampedWindowOrigin(window.frame.origin, for: window)
        let travel = CGPoint(x: velocity.x * 0.1, y: velocity.y * 0.1)
        let firstOrigin = clampedWindowOrigin(
            CGPoint(x: baseOrigin.x + travel.x, y: baseOrigin.y + travel.y),
            for: window
        )
        let secondOrigin = clampedWindowOrigin(
            CGPoint(x: baseOrigin.x - (travel.x * 0.5), y: baseOrigin.y - (travel.y * 0.5)),
            for: window
        )
        let thirdOrigin = clampedWindowOrigin(
            CGPoint(x: baseOrigin.x + (travel.x * 0.25), y: baseOrigin.y + (travel.y * 0.25)),
            for: window
        )

        window.setFrameOrigin(baseOrigin)
        repositionBubble()

        playBounceAnimation()
        animateWindow(to: firstOrigin, duration: 0.15) {
            self.animateWindow(to: secondOrigin, duration: 0.12) {
                self.animateWindow(to: thirdOrigin, duration: 0.1) {
                    window.setFrameOrigin(baseOrigin)
                    self.repositionBubble()
                    completion()
                }
            }
        }
    }

    private func playBounceAnimation() {
        applyAnimation(.bounce, forceState: false)
    }

    private func animateWindow(
        to origin: CGPoint,
        duration: TimeInterval,
        completion: @escaping @MainActor () -> Void
    ) {
        guard let window else {
            completion()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            window.animator().setFrameOrigin(origin)
        } completionHandler: {
            Task { @MainActor in
                self.repositionBubble()
                completion()
            }
        }
    }

    private func clampedWindowOrigin(_ origin: CGPoint, for window: NSWindow) -> CGPoint {
        let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame

        guard let visibleFrame else {
            return origin
        }

        let maxX = visibleFrame.maxX - window.frame.width
        let maxY = visibleFrame.maxY - window.frame.height

        return CGPoint(
            x: min(max(origin.x, visibleFrame.minX), maxX),
            y: min(max(origin.y, visibleFrame.minY), maxY)
        )
    }
}

private enum BubbleInteraction {
    case singleClick
    case doubleClick
}

private extension PetMood.MoodLevel {
    var emoji: String {
        switch self {
        case .happy: return "😊"
        case .normal: return "😐"
        case .sad: return "😢"
        }
    }
}

/// 右键菜单的回调中继：NSMenuItem 需要一个 @objc target，这里把选择映射回 Swift 闭包。
@MainActor
private final class PetMenuTarget: NSObject {
    enum Action {
        case feed, play, pat, rest, home, chat
    }

    static var associatedKey: UInt8 = 0

    private let handler: (Action) -> Void

    init(handler: @escaping (Action) -> Void) {
        self.handler = handler
    }

    @objc func feed(_ sender: NSMenuItem) { handler(.feed) }
    @objc func play(_ sender: NSMenuItem) { handler(.play) }
    @objc func pat(_ sender: NSMenuItem) { handler(.pat) }
    @objc func rest(_ sender: NSMenuItem) { handler(.rest) }
    @objc func home(_ sender: NSMenuItem) { handler(.home) }
    @objc func chat(_ sender: NSMenuItem) { handler(.chat) }
}

@MainActor
private final class PetWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
private final class PetInteractionView: SKView {
    weak var controller: PetWindowController?
    private var hoverTrackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        controller?.handleMouseEntered()
    }

    override func mouseExited(with event: NSEvent) {
        controller?.handleMouseExited()
    }

    override func rightMouseDown(with event: NSEvent) {
        controller?.presentContextMenu(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        controller?.handleMouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        controller?.handleMouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        controller?.handleMouseUp(with: event)
    }
}

@MainActor
private final class PetBubbleView: NSView {
    private let textField: NSTextField
    private let tailHeight: CGFloat = 8
    private let padding = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)

    /// Long AI replies arrive as a single string; without a wrap width the bubble
    /// would stretch across the screen. Wrap at this width instead.
    private let maxTextWidth: CGFloat = 260

    init(text: String) {
        self.textField = NSTextField(labelWithString: text)
        super.init(frame: .zero)

        wantsLayer = true

        textField.font = .systemFont(ofSize: 14, weight: .medium)
        textField.textColor = .white
        textField.alignment = .center
        textField.backgroundColor = .clear
        textField.isBezeled = false
        textField.isEditable = false
        textField.sizeToFit()
        if textField.frame.width > maxTextWidth {
            let cell = textField.cell
            cell?.truncatesLastVisibleLine = false
            cell?.wraps = true
            let wrapped = cell?.cellSize(
                forBounds: NSRect(x: 0, y: 0, width: maxTextWidth, height: .greatestFiniteMagnitude)
            ) ?? NSSize(width: maxTextWidth, height: textField.frame.height)
            textField.setFrameSize(NSSize(width: maxTextWidth, height: ceil(wrapped.height)))
        }

        let size = CGSize(
            width: textField.frame.width + padding.left + padding.right,
            height: textField.frame.height + padding.top + padding.bottom + tailHeight
        )
        frame = NSRect(origin: .zero, size: size)

        // Build bubble shape with tail as a CAShapeLayer
        let shapeLayer = CAShapeLayer()
        let path = CGMutablePath()

        // Bubble body
        let bodyRect = CGRect(
            x: 0,
            y: tailHeight,
            width: size.width,
            height: size.height - tailHeight
        )
        path.addRoundedRect(in: bodyRect, cornerWidth: 12, cornerHeight: 12)

        // Tail triangle
        let midX = size.width / 2
        path.move(to: CGPoint(x: midX - 6, y: tailHeight))
        path.addLine(to: CGPoint(x: midX, y: 0))
        path.addLine(to: CGPoint(x: midX + 6, y: tailHeight))
        path.closeSubpath()

        shapeLayer.path = path
        shapeLayer.fillColor = NSColor(calibratedWhite: 0.15, alpha: 0.92).cgColor
        layer?.addSublayer(shapeLayer)

        addSubview(textField)
        layoutTextField()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var fittingSize: NSSize {
        CGSize(
            width: textField.frame.width + padding.left + padding.right,
            height: textField.frame.height + padding.top + padding.bottom + tailHeight
        )
    }

    override func layout() {
        super.layout()
        layoutTextField()
    }

    private func layoutTextField() {
        textField.frame = NSRect(
            x: padding.left,
            y: tailHeight + padding.bottom,
            width: bounds.width - padding.left - padding.right,
            height: bounds.height - tailHeight - padding.top - padding.bottom
        )
    }
}
