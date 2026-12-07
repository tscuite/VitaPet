import AppKit
import ChatUI
import CoreGraphics
import Localization
import RenderEngine
import ServiceManagement

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    struct PomodoroMenuState {
        let statusText: String
        let startEnabled: Bool
        let pauseTitle: String
        let pauseEnabled: Bool
        let resetEnabled: Bool
        let skipEnabled: Bool
    }

    private let chatController: ChatWindowController
    private let isPetVisible: @MainActor () -> Bool
    private let togglePetVisibilityAction: @MainActor () -> Void
    private let currentPetSize: @MainActor () -> CGFloat
    private let currentMoodLevel: @MainActor () -> PetMood.MoodLevel
    private let currentHappiness: @MainActor () -> Int
    private let resizePetsAction: @MainActor (CGFloat) -> Void
    private let canAddPet: @MainActor () -> Bool
    private let addPetAction: @MainActor () -> Void
    private let removePetAction: @MainActor (UUID) -> Void
    private let listPets: @MainActor () -> [(id: UUID, name: String)]
    private let isPetVisibleForPet: @MainActor (UUID) -> Bool
    private let setPetVisible: @MainActor (UUID, Bool) -> Void
    private let debugTriggerAnimation: @MainActor (String) -> Void
    private let debugTriggerBehavior: @MainActor (String) -> Void
    private let debugListBehaviors: @MainActor () -> [String]
    private let debugTriggerInteraction: @MainActor () -> Void
    private let pomodoroMenuState: @MainActor () -> PomodoroMenuState
    private let startPomodoroAction: @MainActor () -> Void
    private let pauseOrResumePomodoroAction: @MainActor () -> Void
    private let resetPomodoroAction: @MainActor () -> Void
    private let skipPomodoroAction: @MainActor () -> Void
    private let statusItem: NSStatusItem
    private let shuttleMenuController: ShuttleMenuController
    private let inputLockController: InputLockController
    private let addPetMenuItem = NSMenuItem()
    private let removePetMenuItem = NSMenuItem()
    private let toggleMenuItem = NSMenuItem()
    private let showAllPetsMenuItem = NSMenuItem()
    private let miniGamesMenuItem = NSMenuItem(title: L10n.menuMiniGames, action: nil, keyEquivalent: "")
    private let pomodoroMenuItem = NSMenuItem(title: L10n.menuPomodoro, action: nil, keyEquivalent: "")
    private let petSizeMenuItem = NSMenuItem(title: L10n.menuPetSize, action: nil, keyEquivalent: "")
    private var usageIsVisible: (@MainActor () -> Bool)?
    private var usageCanRefresh: (@MainActor () -> Bool)?
    private var usageToggle: (@MainActor () -> Void)?
    private var usageRefresh: (@MainActor () -> Void)?
    private var usageSettings: (@MainActor () -> Void)?
    private let requestAccessibility: @MainActor () -> Void
    private var usageLook: (@MainActor () -> Void)?
    private let usageToggleMenuItem = NSMenuItem()
    private let usageRefreshMenuItem = NSMenuItem()
    private var petVisibilityItems: [(id: UUID, item: NSMenuItem)] = []
    private var cachedMiniGameNames: [String]?
    #if DEBUG
    private var cachedDebugBehaviorNames: [String]?
    #endif
    var onStartGame: ((String) -> Void)?
    var availableMiniGames: (() -> [String])?
    var onInputLockChanged: ((Bool) -> Void)? {
        get { inputLockController.onActiveChanged }
        set { inputLockController.onActiveChanged = newValue }
    }
    private let inputAwarenessEnabled: @MainActor () -> Bool
    private let setInputAwarenessEnabled: @MainActor (Bool) -> Void
    private var petSizeOptions: [(title: String, size: CGFloat)] {
        [
            (L10n.menuSizeSmall, 48),
            (L10n.menuSizeMedium, 72),
            (L10n.menuSizeLarge, 96),
            (L10n.menuSizeExtraLarge, 128)
        ]
    }

    init(
        chatController: ChatWindowController,
        isPetVisible: @escaping @MainActor () -> Bool,
        togglePetVisibility: @escaping @MainActor () -> Void,
        petNameForWindow: @escaping @MainActor (Int) -> String?,
        currentPetSize: @escaping @MainActor () -> CGFloat,
        currentMoodLevel: @escaping @MainActor () -> PetMood.MoodLevel,
        currentHappiness: @escaping @MainActor () -> Int = { 50 },
        resizePets: @escaping @MainActor (CGFloat) -> Void,
        canAddPet: @escaping @MainActor () -> Bool,
        addPet: @escaping @MainActor () -> Void,
        removePet: @escaping @MainActor (UUID) -> Void,
        listPets: @escaping @MainActor () -> [(id: UUID, name: String)],
        isPetVisibleForPet: @escaping @MainActor (UUID) -> Bool = { _ in true },
        setPetVisible: @escaping @MainActor (UUID, Bool) -> Void = { _, _ in },
        pomodoroMenuState: @escaping @MainActor () -> PomodoroMenuState = {
            PomodoroMenuState(
                statusText: L10n.menuPomodoroIdle,
                startEnabled: true,
                pauseTitle: L10n.menuPomodoroPause,
                pauseEnabled: false,
                resetEnabled: false,
                skipEnabled: false
            )
        },
        startPomodoro: @escaping @MainActor () -> Void = {},
        pauseOrResumePomodoro: @escaping @MainActor () -> Void = {},
        resetPomodoro: @escaping @MainActor () -> Void = {},
        skipPomodoro: @escaping @MainActor () -> Void = {},
        debugTriggerAnimation: @escaping @MainActor (String) -> Void = { _ in },
        debugTriggerBehavior: @escaping @MainActor (String) -> Void = { _ in },
        debugListBehaviors: @escaping @MainActor () -> [String] = { [] },
        debugTriggerInteraction: @escaping @MainActor () -> Void = {},
        inputAwarenessEnabled: @escaping @MainActor () -> Bool = { false },
        setInputAwarenessEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        requestAccessibility: @escaping @MainActor () -> Void = {},
        shuttleMenuController: ShuttleMenuController = ShuttleMenuController()
    ) {
        self.chatController = chatController
        self.inputAwarenessEnabled = inputAwarenessEnabled
        self.setInputAwarenessEnabled = setInputAwarenessEnabled
        self.requestAccessibility = requestAccessibility
        self.isPetVisible = isPetVisible
        self.togglePetVisibilityAction = togglePetVisibility
        self.inputLockController = InputLockController(petNameForWindow: petNameForWindow)
        self.currentPetSize = currentPetSize
        self.currentMoodLevel = currentMoodLevel
        self.currentHappiness = currentHappiness
        self.resizePetsAction = resizePets
        self.canAddPet = canAddPet
        self.addPetAction = addPet
        self.removePetAction = removePet
        self.listPets = listPets
        self.isPetVisibleForPet = isPetVisibleForPet
        self.setPetVisible = setPetVisible
        self.pomodoroMenuState = pomodoroMenuState
        self.startPomodoroAction = startPomodoro
        self.pauseOrResumePomodoroAction = pauseOrResumePomodoro
        self.resetPomodoroAction = resetPomodoro
        self.skipPomodoroAction = skipPomodoro
        self.debugTriggerAnimation = debugTriggerAnimation
        self.debugTriggerBehavior = debugTriggerBehavior
        self.debugListBehaviors = debugListBehaviors
        self.debugTriggerInteraction = debugTriggerInteraction
        self.shuttleMenuController = shuttleMenuController
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        super.init()

        configureStatusItem()
        configureMenu()
    }

    func menuWillOpen(_ menu: NSMenu) { usageLook?() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateToggleTitle()
        updatePetSizeMenuState()
        addPetMenuItem.isEnabled = canAddPet()
        updateRemovePetMenu()
        if let petVisibilityMenu = toggleMenuItem.submenu {
            updatePetVisibilityMenu(petVisibilityMenu)
        }
        updateMiniGamesMenu(in: menu)
        updatePomodoroMenu()
        updateUsageMenu()
        #if DEBUG
        updateDebugMenu(in: menu)
        #endif
        refreshMoodTooltip()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleInputAwareness(_:)) {
            item.state = inputAwarenessState()
            return true
        }
        if item.action == #selector(lockInput) {
            // Missing permission must stay clickable so the item can open its settings pane.
            return isPetVisible()
        }
        guard item.action == #selector(toggleLaunchAtLogin) else { return true }
        guard isRunningFromAppBundle else { return false }

        let status = SMAppService.mainApp.status
        item.state = status == .enabled ? .on : .off
        item.title = L10n.tr(status == .requiresApproval ? "menu.launch_at_login_approval" : "menu.launch_at_login")
        return true
    }

    private var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    /// ✓ on and listening, – on but Input Monitoring not granted yet, ☐ off.
    private func inputAwarenessState() -> NSControl.StateValue {
        guard inputAwarenessEnabled() else { return .off }
        return CGPreflightListenEventAccess() ? .on : .mixed
    }

    @objc private func toggleInputAwareness(_ sender: NSMenuItem) {
        setInputAwarenessEnabled(!inputAwarenessEnabled())
        sender.state = inputAwarenessState()
    }

    @objc private func lockInput() {
        guard isPetVisible() else { return }
        guard inputLockController.hasAccessibilityAccess else {
            requestAccessibility()
            return
        }
        inputLockController.lock()
    }

    @objc private func toggleLaunchAtLogin() {
        guard isRunningFromAppBundle else { return }
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            // A main app may report .notFound until it is registered for the first time.
            case .notRegistered, .notFound: try service.register()
            case .requiresApproval: break
            default: return
            }
        } catch {
            if service.status != .requiresApproval {
                let alert = NSAlert()
                alert.messageText = L10n.tr("menu.launch_at_login_error")
                alert.informativeText = error.localizedDescription
                NSApp.activate()
                alert.runModal()
                return
            }
        }

        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    func configureUsageBar(
        isVisible: @escaping @MainActor () -> Bool,
        canRefresh: @escaping @MainActor () -> Bool,
        toggle: @escaping @MainActor () -> Void,
        refresh: @escaping @MainActor () -> Void,
        settings: @escaping @MainActor () -> Void,
        onLook: @escaping @MainActor () -> Void = {}
    ) {
        usageIsVisible = isVisible
        usageCanRefresh = canRefresh
        usageToggle = toggle
        usageRefresh = refresh
        usageSettings = settings
        usageLook = onLook
        updateUsageMenu()
    }

    private func updateUsageMenu() {
        let visible = usageIsVisible?() ?? false
        usageToggleMenuItem.title = visible ? L10n.tr("usage.menu.hide") : L10n.tr("usage.menu.show")
        usageToggleMenuItem.state = visible ? .on : .off
        usageRefreshMenuItem.isEnabled = usageCanRefresh?() ?? false
    }

    @objc private func toggleUsageBar() {
        usageToggle?()
        updateUsageMenu()
    }

    @objc private func refreshUsageBar() { usageRefresh?() }
    @objc private func openUsageSettings() { usageSettings?() }

    @objc
    private func openCompanionHome() {
        chatController.showCompanionHome()
    }

    @objc
    private func openChat() {
        chatController.showChat()
    }

    @objc
    private func openSettings() {
        chatController.showSettings()
    }

    @objc
    private func openActivityLog() {
        chatController.showActivityLog()
    }

    @objc
    private func openStatistics() {
        chatController.showStatistics()
    }

    @objc
    private func togglePetVisibility() {
        togglePetVisibilityAction()
        updatePetVisibilityMenuItems()
    }

    /// The 显示宠物 submenu holds the all-pets toggle plus one show/hide row per pet.
    private func updatePetVisibilityMenu(_ submenu: NSMenu) {
        let pets = listPets()
        if petVisibilityItems.map(\.id) != pets.map(\.id) {
            submenu.removeAllItems()
            petVisibilityItems = []
            submenu.addItem(showAllPetsMenuItem)
            submenu.addItem(.separator())
            for pet in pets {
                let item = NSMenuItem(title: pet.name, action: #selector(togglePetVisibilityForPet(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = pet.id
                submenu.addItem(item)
                petVisibilityItems.append((pet.id, item))
            }
        }
        updatePetVisibilityMenuItems()
    }

    private func updatePetVisibilityMenuItems() {
        let anyVisible = isPetVisible()
        showAllPetsMenuItem.title = anyVisible ? L10n.menuHideAllPets : L10n.menuShowAllPets
        toggleMenuItem.image = NSImage(systemSymbolName: anyVisible ? "eye" : "eye.slash", accessibilityDescription: nil)
        for (id, item) in petVisibilityItems {
            item.state = isPetVisibleForPet(id) ? .on : .off
        }
    }

    @objc
    private func togglePetVisibilityForPet(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        setPetVisible(id, !isPetVisibleForPet(id))
        updatePetVisibilityMenuItems()
    }

    @objc
    private func addPet() {
        addPetAction()
        addPetMenuItem.isEnabled = canAddPet()
    }

    @objc
    private func resizePet(_ sender: NSMenuItem) {
        resizePetsAction(CGFloat(sender.tag))
        updatePetSizeMenuState()
    }

    @objc
    private func terminate() {
        NSApplication.shared.terminate(nil)
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else {
            return
        }

        button.image = Self.makeStatusBarImage()
        button.imageScaling = .scaleProportionallyDown
        button.imagePosition = .imageOnly
        button.image?.isTemplate = true
        button.image?.accessibilityDescription = "VitaPet"
        button.toolTip = tooltip(for: currentMoodLevel(), happiness: currentHappiness())
    }

    private func configureMenu() {
        let menu = NSMenu()
        menu.delegate = self

        addMenuItem(to: menu, title: L10n.menuChat, symbolName: "bubble.left", action: #selector(openChat))
        menu.addItem(.separator())

        let pluginsItem = NSMenuItem(title: L10n.menuPlugins, action: nil, keyEquivalent: "")
        pluginsItem.image = NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)
        let pluginsMenu = NSMenu(title: pluginsItem.title)
        pluginsMenu.autoenablesItems = false
        pluginsItem.submenu = pluginsMenu

        let usageItem = NSMenuItem(title: L10n.tr("usage.menu.title"), action: nil, keyEquivalent: "")
        usageItem.image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: nil)
        let usageMenu = NSMenu(title: usageItem.title)
        usageMenu.autoenablesItems = false
        usageMenu.delegate = self
        usageToggleMenuItem.target = self
        usageToggleMenuItem.action = #selector(toggleUsageBar)
        usageMenu.addItem(usageToggleMenuItem)
        usageRefreshMenuItem.title = L10n.tr("usage.menu.refresh")
        usageRefreshMenuItem.target = self
        usageRefreshMenuItem.action = #selector(refreshUsageBar)
        usageMenu.addItem(usageRefreshMenuItem)
        addMenuItem(to: usageMenu, title: L10n.tr("usage.menu.settings"), symbolName: "gearshape", action: #selector(openUsageSettings))
        usageItem.submenu = usageMenu
        pluginsMenu.addItem(usageItem)
        pluginsMenu.addItem(shuttleMenuController.menuItem)

        updateUsageMenu()

        pomodoroMenuItem.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        pomodoroMenuItem.submenu = makePomodoroMenu()
        pomodoroMenuItem.tag = 996
        menu.addItem(pomodoroMenuItem)

        miniGamesMenuItem.image = NSImage(systemSymbolName: "gamecontroller", accessibilityDescription: nil)
        miniGamesMenuItem.submenu = NSMenu(title: L10n.menuMiniGames)
        miniGamesMenuItem.tag = 997
        menu.addItem(miniGamesMenuItem)
        menu.addItem(pluginsItem)
        menu.addItem(.separator())

        addMenuItem(to: menu, title: L10n.tr("home.title"), symbolName: "house", action: #selector(openCompanionHome))

        let petManagementItem = NSMenuItem(title: L10n.settingsPetManagement, action: nil, keyEquivalent: "")
        petManagementItem.image = NSImage(systemSymbolName: "pawprint", accessibilityDescription: nil)
        let petMenu = NSMenu(title: petManagementItem.title)
        petMenu.autoenablesItems = false
        petMenu.delegate = self
        petManagementItem.submenu = petMenu
        menu.addItem(petManagementItem)

        addPetMenuItem.title = L10n.menuAddPet
        addPetMenuItem.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil)
        addPetMenuItem.target = self
        addPetMenuItem.action = #selector(addPet)
        petMenu.addItem(addPetMenuItem)

        removePetMenuItem.title = L10n.menuRemovePet
        removePetMenuItem.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: nil)
        removePetMenuItem.submenu = NSMenu(title: L10n.menuRemovePet)
        petMenu.addItem(removePetMenuItem)

        petMenu.addItem(.separator())
        petSizeMenuItem.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
        petSizeMenuItem.submenu = makePetSizeMenu()
        petMenu.addItem(petSizeMenuItem)

        toggleMenuItem.title = L10n.menuShowPet
        showAllPetsMenuItem.target = self
        showAllPetsMenuItem.action = #selector(togglePetVisibility)
        let petVisibilityMenu = NSMenu(title: L10n.menuShowPet)
        petVisibilityMenu.autoenablesItems = false
        toggleMenuItem.submenu = petVisibilityMenu
        menu.addItem(toggleMenuItem)

        menu.addItem(.separator())
        addMenuItem(to: menu, title: L10n.tr("menu.screen_lock"), symbolName: "lock.shield", action: #selector(lockInput), keyEquivalent: "1")
        addMenuItem(to: menu, title: L10n.menuActivityLog, symbolName: "list.bullet.rectangle", action: #selector(openActivityLog))
        addMenuItem(to: menu, title: L10n.menuStatistics, symbolName: "chart.bar", action: #selector(openStatistics))
        addMenuItem(to: menu, title: L10n.tr("menu.input_awareness"), symbolName: "keyboard", action: #selector(toggleInputAwareness(_:)))
        addMenuItem(to: menu, title: L10n.tr("menu.launch_at_login"), symbolName: "power.circle", action: #selector(toggleLaunchAtLogin))
        addMenuItem(to: menu, title: L10n.menuSettings, symbolName: "gearshape", action: #selector(openSettings), keyEquivalent: ",")

        #if DEBUG
        menu.addItem(.separator())
        let debugItem = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
        debugItem.image = NSImage(systemSymbolName: "ladybug", accessibilityDescription: nil)
        debugItem.submenu = makeDebugMenu()
        debugItem.tag = 998
        menu.addItem(debugItem)
        #endif

        menu.addItem(.separator())

        addMenuItem(to: menu, title: L10n.menuQuit, symbolName: "power", action: #selector(terminate), keyEquivalent: "q")

        statusItem.menu = menu
        updateToggleTitle()
        refreshMoodTooltip()
    }

    private func updateMiniGamesMenu(in menu: NSMenu) {
        guard let gameItem = menu.items.first(where: { $0.tag == 997 }) else { return }

        let games = availableMiniGames?() ?? []
        if cachedMiniGameNames == games, gameItem.submenu != nil {
            gameItem.isEnabled = true
            return
        }

        cachedMiniGameNames = games
        let submenu = NSMenu(title: L10n.menuMiniGames)
        if games.isEmpty {
            let item = NSMenuItem(title: L10n.menuNoMiniGames, action: nil, keyEquivalent: "")
            item.isEnabled = false
            submenu.addItem(item)
            gameItem.isEnabled = true
        } else {
            for game in games {
                let item = NSMenuItem(title: game, action: #selector(startMiniGame(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = game
                submenu.addItem(item)
            }
            gameItem.isEnabled = true
        }

        gameItem.submenu = submenu
    }

    private func makePomodoroMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.menuPomodoro)

        // Read-only header that reflects the current timer phase + remaining time.
        let statusHeader = NSMenuItem(title: L10n.menuPomodoroIdle, action: nil, keyEquivalent: "")
        statusHeader.isEnabled = false
        menu.addItem(statusHeader)

        menu.addItem(NSMenuItem(title: L10n.menuPomodoroStart, action: #selector(startPomodoro), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L10n.menuPomodoroPause, action: #selector(pauseOrResumePomodoro), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L10n.menuPomodoroReset, action: #selector(resetPomodoro), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L10n.menuPomodoroSkip, action: #selector(skipPomodoro), keyEquivalent: ""))

        // The status header has no action; wire targets only on the action items.
        for item in menu.items where item.action != nil {
            item.target = self
        }

        return menu
    }

    func refreshPomodoroMenuState() {
        updatePomodoroMenu()
    }

    private func updatePomodoroMenu() {
        guard let submenu = pomodoroMenuItem.submenu else {
            return
        }

        let state = pomodoroMenuState()
        submenu.items[safe: 0]?.title = state.statusText
        submenu.items[safe: 1]?.isEnabled = state.startEnabled
        submenu.items[safe: 2]?.title = state.pauseTitle
        submenu.items[safe: 2]?.isEnabled = state.pauseEnabled
        submenu.items[safe: 3]?.isEnabled = state.resetEnabled
        submenu.items[safe: 4]?.isEnabled = state.skipEnabled
    }

    func refreshMoodTooltip() {
        statusItem.button?.toolTip = tooltip(for: currentMoodLevel(), happiness: currentHappiness())
    }

    private func updateToggleTitle() {
        updatePetVisibilityMenuItems()
    }

    private func makePetSizeMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.menuPetSize)

        for option in petSizeOptions {
            let item = NSMenuItem(
                title: option.title,
                action: #selector(resizePet(_:)),
                keyEquivalent: ""
            )
            item.tag = Int(option.size)
            item.target = self
            menu.addItem(item)
        }

        return menu
    }

    private func updatePetSizeMenuState() {
        guard let submenu = petSizeMenuItem.submenu else {
            return
        }

        let currentSize = Int(currentPetSize().rounded())
        for item in submenu.items {
            item.state = item.tag == currentSize ? .on : .off
        }
    }

    private func updateRemovePetMenu() {
        let pets = listPets()
        let submenu = NSMenu(title: L10n.menuRemovePet)
        if pets.count > 1 {
            for pet in pets {
                let item = NSMenuItem(title: pet.name, action: #selector(removePetMenuAction(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = pet.id
                submenu.addItem(item)
            }
        } else {
            let item = NSMenuItem(title: L10n.menuKeepOnePet, action: nil, keyEquivalent: "")
            item.isEnabled = false
            submenu.addItem(item)
        }
        removePetMenuItem.submenu = submenu
        removePetMenuItem.isEnabled = pets.count > 1
    }

    @objc
    private func removePetMenuAction(_ sender: NSMenuItem) {
        guard let petId = sender.representedObject as? UUID else { return }
        removePetAction(petId)
    }

    @objc
    private func startMiniGame(_ sender: NSMenuItem) {
        guard let game = sender.representedObject as? String else { return }
        onStartGame?(game)
    }

    @objc
    private func startPomodoro() {
        startPomodoroAction()
        updatePomodoroMenu()
    }

    @objc
    private func pauseOrResumePomodoro() {
        pauseOrResumePomodoroAction()
        updatePomodoroMenu()
    }

    @objc
    private func resetPomodoro() {
        resetPomodoroAction()
        updatePomodoroMenu()
    }

    @objc
    private func skipPomodoro() {
        skipPomodoroAction()
        updatePomodoroMenu()
    }

    #if DEBUG
    private func makeDebugMenu() -> NSMenu {
        NSMenu(title: "Debug")
    }

    private func updateDebugMenu(in menu: NSMenu) {
        guard let debugItem = menu.items.first(where: { $0.tag == 998 }) else { return }
        let behaviorNames = debugListBehaviors()
        if cachedDebugBehaviorNames == behaviorNames, debugItem.submenu?.items.isEmpty == false {
            return
        }

        cachedDebugBehaviorNames = behaviorNames
        let submenu = NSMenu(title: "Debug")

        // ── Animations ──
        let animHeader = NSMenuItem(title: "Animations", action: nil, keyEquivalent: "")
        animHeader.isEnabled = false
        animHeader.image = NSImage(systemSymbolName: "film", accessibilityDescription: nil)
        submenu.addItem(animHeader)
        let playImage = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
        for state in AnimationState.allCases.sorted(by: { $0.rawValue < $1.rawValue }) {
            let item = NSMenuItem(title: state.rawValue, action: #selector(debugAnimationAction(_:)), keyEquivalent: "")
            item.target = self
            item.image = playImage
            item.representedObject = state.rawValue
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        // ── Behaviors ──
        let behaviorHeader = NSMenuItem(title: "Behaviors", action: nil, keyEquivalent: "")
        behaviorHeader.isEnabled = false
        behaviorHeader.image = NSImage(systemSymbolName: "bolt", accessibilityDescription: nil)
        submenu.addItem(behaviorHeader)
        let boltImage = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)
        for name in behaviorNames {
            let item = NSMenuItem(title: name, action: #selector(debugBehaviorAction(_:)), keyEquivalent: "")
            item.target = self
            item.image = boltImage
            item.representedObject = name
            submenu.addItem(item)
        }

        debugItem.submenu = submenu
    }

    @objc
    private func debugAnimationAction(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        debugTriggerAnimation(name)
    }

    @objc
    private func debugBehaviorAction(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        debugTriggerBehavior(name)
    }

    #endif

    private func addMenuItem(to menu: NSMenu, title: String, symbolName: String, action: Selector, keyEquivalent: String = "") {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
    }

    private static func statusBarIconPointSize() -> CGFloat {
        let thickness = NSStatusBar.system.thickness
        return max(18, min(22, thickness - 1))
    }

    private static func makeStatusBarImage() -> NSImage {
        let pointSize = statusBarIconPointSize()
        return makeTemplateCatBubbleIcon(pointSize: pointSize)
    }

    /// Draw a compact brand mark instead of relying on whichever SF Symbol set
    /// happens to be available on the host macOS version.
    private static func makeTemplateCatBubbleIcon(pointSize: CGFloat) -> NSImage {
        let scale: CGFloat = 8
        let canvas = pointSize * scale
        let image = NSImage(size: NSSize(width: canvas, height: canvas), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else {
                return false
            }
            
            // Ultra-high rendering quality and anti-aliasing for menu bar precision
            ctx.setShouldAntialias(true)
            ctx.setAllowsAntialiasing(true)
            ctx.interpolationQuality = .high

            let inset = canvas * 0.15
            let glyph = NSRect(
                x: inset,
                y: inset,
                width: canvas - inset * 2,
                height: canvas - inset * 2
            )
            let gw = glyph.width
            let gh = glyph.height
            let gx = glyph.minX
            let gy = glyph.minY

            // Menu bar icons must be solid black paths (rendered as a template)
            let strokeColor = NSColor.black
            let strokeWidth = canvas * 0.095

            // ── Cat face: line-art stroke style ───────────────────────
            let cx  = gx + gw * 0.50
            let fr  = gw * 0.40
            let fcy = gy + gh * 0.40

            let head = NSBezierPath()
            head.lineJoinStyle = .miter
            head.lineCapStyle  = .round
            head.lineWidth     = strokeWidth

            head.move(to: NSPoint(x: cx,       y: fcy - fr))
            head.curve(to: NSPoint(x: cx + fr, y: fcy),
                       controlPoint1: NSPoint(x: cx + fr * 0.552, y: fcy - fr),
                       controlPoint2: NSPoint(x: cx + fr,         y: fcy - fr * 0.552))
            head.curve(to: NSPoint(x: cx + fr * 0.70, y: fcy + fr * 0.70),
                       controlPoint1: NSPoint(x: cx + fr,          y: fcy + fr * 0.35),
                       controlPoint2: NSPoint(x: cx + fr * 0.88,   y: fcy + fr * 0.58))
            head.curve(to: NSPoint(x: cx + fr * 0.22, y: fcy + fr * 0.88),
                       controlPoint1: NSPoint(x: cx + fr * 0.72, y: fcy + fr * 1.22),
                       controlPoint2: NSPoint(x: cx + fr * 0.20, y: fcy + fr * 1.22))
            head.curve(to: NSPoint(x: cx - fr * 0.22, y: fcy + fr * 0.88),
                       controlPoint1: NSPoint(x: cx + fr * 0.10, y: fcy + fr * 0.72),
                       controlPoint2: NSPoint(x: cx - fr * 0.10, y: fcy + fr * 0.72))
            head.curve(to: NSPoint(x: cx - fr * 0.70, y: fcy + fr * 0.70),
                       controlPoint1: NSPoint(x: cx - fr * 0.20, y: fcy + fr * 1.22),
                       controlPoint2: NSPoint(x: cx - fr * 0.72, y: fcy + fr * 1.22))
            head.curve(to: NSPoint(x: cx - fr, y: fcy),
                       controlPoint1: NSPoint(x: cx - fr * 0.88,   y: fcy + fr * 0.58),
                       controlPoint2: NSPoint(x: cx - fr,           y: fcy + fr * 0.35))
            head.curve(to: NSPoint(x: cx,      y: fcy - fr),
                       controlPoint1: NSPoint(x: cx - fr,           y: fcy - fr * 0.552),
                       controlPoint2: NSPoint(x: cx - fr * 0.552,   y: fcy - fr))
            head.close()
            strokeColor.setStroke()
            head.stroke()

            let eyeR  = fr * 0.13
            let eyeY  = fcy + fr * 0.12
            let eyeOX = fr * 0.38
            strokeColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: cx - eyeOX - eyeR, y: eyeY - eyeR,
                                        width: eyeR * 2, height: eyeR * 2)).fill()
            NSBezierPath(ovalIn: NSRect(x: cx + eyeOX - eyeR, y: eyeY - eyeR,
                                        width: eyeR * 2, height: eyeR * 2)).fill()

            let noseY = fcy - fr * 0.10
            let ns    = fr * 0.10
            let nose  = NSBezierPath()
            nose.move(to: NSPoint(x: cx - ns, y: noseY + ns * 0.65))
            nose.line(to: NSPoint(x: cx + ns, y: noseY + ns * 0.65))
            nose.line(to: NSPoint(x: cx,      y: noseY - ns * 0.65))
            nose.close()
            strokeColor.setFill()
            nose.fill()
            
            return true
        }
        image.size = NSSize(width: pointSize, height: pointSize)
        image.isTemplate = true
        return image
    }

    private func tooltip(for level: PetMood.MoodLevel, happiness: Int) -> String {
        switch level {
        case .happy:
            return L10n.statusMoodHappy(happiness)
        case .normal:
            return L10n.statusMoodNormal(happiness)
        case .sad:
            return L10n.statusMoodSad(happiness)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        guard indices.contains(index) else {
            return nil
        }
        return self[index]
    }
}
