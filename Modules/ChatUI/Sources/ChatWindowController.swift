import AppKit
import AIEngine
import EventBus
import Localization
import SwiftUI

@MainActor
public final class ChatWindowController: NSWindowController {
    private let chatViewModel: ChatViewModel
    private let pluginSettingsViewModel: PluginSettingsViewModel
    private let activityLogViewModel: ActivityLogViewModel
    private let statisticsViewModel: StatisticsViewModel
    private let contentContainer: NSView
    private var makeCompanionHome: (@MainActor (UUID?) -> CompanionHomeView)?
    private lazy var chatHostingSurface = ReusableHostingSurface<
        TabbedChatView,
        NSHostingView<TabbedChatView>
    >(
        factory: { NSHostingView(rootView: $0) },
        update: { hostingView, rootView in
            hostingView.rootView = rootView
        }
    )
    private var settingsSurfaceRevision = HostingSurfaceRevision()
    private lazy var settingsHostingSurface = ReusableHostingSurface<
        VersionedHostingRoot<SettingsView>,
        NSHostingView<VersionedHostingRoot<SettingsView>>
    >(
        factory: { NSHostingView(rootView: $0) },
        update: { hostingView, rootView in
            hostingView.rootView = rootView
        }
    )
    private var loadSpritePackItems: @MainActor () -> [SpritePackDisplayItem] = { [] }
    private var selectedSpritePackID: @MainActor () -> String = { "default" }
    private var onSelectSpritePack: @MainActor (String) -> Void = { _ in }
    private var onImportPack: @MainActor () async -> String? = { nil }
    private var onExportPack: @MainActor (String) async -> String? = { _ in nil }
    private var onDeletePack: @MainActor (String) async -> String? = { _ in nil }
    private var onRevealInFinder: @MainActor (String) -> Void = { _ in }
    private var onDeletePlugin: @MainActor (String) async -> String? = { _ in nil }
    private var onRevealPluginInFinder: @MainActor (String) -> Void = { _ in }
    private var onReloadPlugins: @MainActor () async -> String? = { nil }
    private var onCreateTemplate: @MainActor () async -> String? = { nil }
    private var onBuildSpritePack: @MainActor (String, [String: [URL]]) async -> String? = { _, _ in nil }
    private var aiEndpoint: @MainActor () -> String = { "http://localhost:11434" }
    private var aiBackend: @MainActor () -> AIEngine.AIBackend = { .ollama }
    private var aiModel: @MainActor () -> String = { "llama3.2" }
    private var aiStatus: @MainActor () -> AIEngineStatus = { .notConfigured }
    private var openAIApiKey: @MainActor () -> String = { "" }
    private var mcpServersJSON: @MainActor () -> String = { "" }
    private var aiSystemPrompt: @MainActor () -> String = { "" }
    private var memoryWorkerEnabled: @MainActor () -> Bool = { false }
    private var memoryWorkerEndpoint: @MainActor () -> String = { "https://memory.example.com" }
    private var memoryWorkerAuthMode: @MainActor () -> String = { "signed" }
    private var memoryWorkerSecret: @MainActor () -> String = { "" }
    private var memoryWorkerScope: @MainActor () -> String = { "general" }
    private var memoryWorkerQueryLimit: @MainActor () -> Int = { 50 }
    private var onTestConnection: @MainActor () -> Void = {}
    private var onTestAIMemoryConnection: @MainActor () async -> String? = { nil }
    private var onTestAIMemoryWrite: @MainActor () async -> String? = { nil }
    private var onSaveAIConfig: @MainActor (String, String, String, AIEngine.AIBackend, String, String) -> String? = { _, _, _, _, _, _ in nil }
    private var onSaveAIMemoryConfig: @MainActor (Bool, String, String, String, String, Int) -> Void = { _, _, _, _, _, _ in }
    private var githubToken: @MainActor () -> String = { "" }
    private var webhookEnabled: @MainActor () -> Bool = { false }
    private var webhookPort: @MainActor () -> Int = { 19280 }
    private var webhookSecret: @MainActor () -> String = { "" }
    private var onSaveNotificationConfig: @MainActor (String, Bool, Int, String) -> Void = { _, _, _, _ in }
    private var chatWindowTranslucencyEnabled: @MainActor () -> Bool = { false }
    private var chatWindowOpacity: @MainActor () -> Double = { 1.0 }
    private var onSaveChatAppearance: @MainActor (Bool, Double) -> Void = { _, _ in }
    private var storageSummary: @MainActor () -> String = { L10n.tr("settings.storage.info_unavailable") }
    private var onRefreshStorage: @MainActor () async -> String = { L10n.tr("settings.storage.refreshed") }
    private var onMaintainStorage: @MainActor () async -> String = { L10n.tr("settings.storage.maintenance_unavailable") }
    private var petProfiles: @MainActor () -> [PetProfileItem] = { [] }
    private var onUpdatePet: @MainActor (UUID, String, String, Double, String, String, String, String) -> Void = { _, _, _, _, _, _, _, _ in }
    private var onUpdatePetSound: @MainActor (UUID, Bool?, Float?) -> Void = { _, _, _ in }
    private var onUpdatePetLanguage: @MainActor (UUID, [String: [String]]?) -> String? = { _, _ in nil }
    private var onUpdatePetDesk: @MainActor (UUID, String, Bool, Bool, String) -> Void = { _, _, _, _, _ in }
    private var onRemovePet: @MainActor (UUID) -> Void = { _ in }
    private var onAddPet: @MainActor () -> Void = {}
    private var canAddMorePets: @MainActor () -> Bool = { true }
    private var onResetLanguage: @MainActor (UUID) -> Void = { _ in }
    private var onResetAttributes: @MainActor (UUID) -> Void = { _ in }
    private var onResetAll: @MainActor (UUID) -> Void = { _ in }
    private var desktopAwarenessEnabled: @MainActor () -> Bool = { true }
    private var desktopAwarenessRules: @MainActor () -> [AppBehaviorRule] = { [] }
    private var onSetDesktopAwarenessEnabled: @MainActor (Bool) -> Void = { _ in }
    private var onRequestAccessibility: @MainActor () -> Void = {}
    private var onSaveDesktopAwarenessRules: @MainActor ([AppBehaviorRule]) -> String? = { _ in nil }
    private var soundEnabled: @MainActor () -> Bool = { false }
    private var soundVolume: @MainActor () -> Double = { 0.5 }
    private var onSetSoundEnabled: @MainActor (Bool) -> Void = { _ in }
    private var onSetSoundVolume: @MainActor (Float) -> Void = { _ in }
    private var weatherAwarenessEnabled: @MainActor () -> Bool = { true }
    private var currentWeatherSummary: @MainActor () -> String? = { nil }
    private var onSetWeatherAwarenessEnabled: @MainActor (Bool) -> Void = { _ in }
    private var weatherLatitude: @MainActor () -> Double? = { nil }
    private var weatherLongitude: @MainActor () -> Double? = { nil }
    private var onSaveWeatherLocation: @MainActor (Double?, Double?) -> Void = { _, _ in }
    private var weatherRefreshMinutes: @MainActor () -> Int = { 120 }
    private var onSetWeatherRefreshInterval: @MainActor (Double) -> Void = { _ in }
    private var onCreatePlugin: @MainActor (String, String, String) async -> String? = { _, _, _ in nil }
    private var listAvailablePets: @MainActor () -> [(id: UUID, name: String)] = { [] }
    private var onDeleteConversation: @MainActor (String) -> Void = { _ in }
    private var onUpdateConversationParticipants: @MainActor (String, [UUID]) -> Void = { _, _ in }

    public convenience init(
        chatViewModel: ChatViewModel = ChatViewModel(),
        pluginSettingsViewModel: PluginSettingsViewModel = PluginSettingsViewModel(loadPlugins: { [] }, setEnabled: { _, _ in }),
        activityLogViewModel: ActivityLogViewModel = ActivityLogViewModel(loadEvents: { _, _ in [] }),
        statisticsViewModel: StatisticsViewModel = StatisticsViewModel()
    ) {
        let contentRect = NSRect(x: 0, y: 0, width: 860, height: 640)
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )

        window.title = "VitaPet"
        window.level = .normal
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 580)
        window.center()
        let contentContainer = NSView(frame: contentRect)
        window.contentView = contentContainer

        self.init(
            window: window,
            contentContainer: contentContainer,
            chatViewModel: chatViewModel,
            pluginSettingsViewModel: pluginSettingsViewModel,
            activityLogViewModel: activityLogViewModel,
            statisticsViewModel: statisticsViewModel
        )
        shouldCascadeWindows = true
        configureToolbar()
    }

    private init(
        window: NSWindow,
        contentContainer: NSView,
        chatViewModel: ChatViewModel,
        pluginSettingsViewModel: PluginSettingsViewModel,
        activityLogViewModel: ActivityLogViewModel,
        statisticsViewModel: StatisticsViewModel
    ) {
        self.chatViewModel = chatViewModel
        self.pluginSettingsViewModel = pluginSettingsViewModel
        self.activityLogViewModel = activityLogViewModel
        self.statisticsViewModel = statisticsViewModel
        self.contentContainer = contentContainer
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    public func configureCompanionHome(_ makeContent: @escaping @MainActor (UUID?) -> CompanionHomeView) {
        makeCompanionHome = makeContent
    }

    public func showCompanionHome(forPetId petId: UUID? = nil) {
        guard let makeCompanionHome else { return }
        window?.title = "VitaPet"
        displayContentView(NSHostingView(rootView: makeCompanionHome(petId)))
        orderFrontWindow(selecting: .vitapetHome)
    }

    public func showChat(forPetId petId: UUID? = nil) {
        if let petId {
            chatViewModel.selectConversation("single_\(petId.uuidString)")
        }
        window?.title = "VitaPet"
        // Keep the title bar opaque so SwiftUI's NavigationSplitView doesn't render its toolbar
        // region on top of the scrollable chat content (otherwise messages appear to bleed into
        // the titlebar area when scrolling).
        window?.titlebarAppearsTransparent = false
        window?.titleVisibility = .visible
        window?.styleMask.remove(.fullSizeContentView)

        chatHostingSurface.invalidate()
        let chatContentView = chatHostingSurface.resolve {
            TabbedChatView(
                viewModel: chatViewModel,
                availablePets: listAvailablePets(),
                chatAppearance: currentChatAppearanceSettings(),
                onSaveChatAppearance: { [weak self] enabled, opacity in
                    self?.saveAndApplyChatAppearance(enabled: enabled, opacity: opacity)
                },
                onOpenSettings: { [weak self] in
                    self?.showSettings()
                }
            )
        }
        displayContentView(chatContentView)
        if let window, window.frame.width < 760 {
            window.setContentSize(NSSize(width: 860, height: 640))
            window.center()
        }
        orderFrontWindow(selecting: .vitapetChat)
    }

    public func showSettings() {
        window?.title = "VitaPet"
        let settingsRevision = settingsSurfaceRevision.value
        let settingsContentView = settingsHostingSurface.resolve {
            VersionedHostingRoot(
                revision: settingsRevision,
                content: SettingsView(
                    pluginSettingsViewModel: pluginSettingsViewModel,
                    petProfiles: petProfiles(),
                    loadPetProfiles: petProfiles,
                    spritePackItems: loadSpritePackItems(),
                    selectedSpritePackID: selectedSpritePackID(),
                    onSelectSpritePack: { [weak self] id in
                        guard let self else {
                            return
                        }
                        onSelectSpritePack(id)
                        invalidateSettingsSurface()
                    },
                    onImportPack: { [weak self] in
                        guard let self else {
                            return nil
                        }
                        let error = await onImportPack()
                        if error == nil {
                            invalidateSettingsSurface()
                        }
                        return error
                    },
                    onExportPack: onExportPack,
                    onDeletePack: { [weak self] id in
                        guard let self else {
                            return nil
                        }
                        let error = await onDeletePack(id)
                        if error == nil {
                            invalidateSettingsSurface()
                        }
                        return error
                    },
                    onRevealInFinder: onRevealInFinder,
                    onCreateTemplate: { [weak self] in
                        guard let self else {
                            return nil
                        }
                        let error = await onCreateTemplate()
                        if error == nil {
                            invalidateSettingsSurface()
                        }
                        return error
                    },
                    ollamaEndpoint: aiEndpoint(),
                    aiBackend: aiBackend(),
                    ollamaModel: aiModel(),
                    openAIApiKey: openAIApiKey(),
                    mcpServersJSON: mcpServersJSON(),
                    aiSystemPrompt: aiSystemPrompt(),
                    memoryWorkerEnabled: memoryWorkerEnabled(),
                    memoryWorkerEndpoint: memoryWorkerEndpoint(),
                    memoryWorkerAuthMode: memoryWorkerAuthMode(),
                    memoryWorkerSecret: memoryWorkerSecret(),
                    memoryWorkerScope: memoryWorkerScope(),
                    memoryWorkerQueryLimit: memoryWorkerQueryLimit(),
                    githubToken: githubToken(),
                    webhookEnabled: webhookEnabled(),
                    webhookPort: webhookPort(),
                    webhookSecret: webhookSecret(),
                    aiStatus: aiStatus(),
                    aiStatusProvider: aiStatus,
                    onTestConnection: onTestConnection,
                    onTestAIMemoryConnection: onTestAIMemoryConnection,
                    onTestAIMemoryWrite: onTestAIMemoryWrite,
                    onSaveAIConfig: onSaveAIConfig,
                    onSaveAIMemoryConfig: onSaveAIMemoryConfig,
                    onSaveNotificationConfig: onSaveNotificationConfig,
                    onUpdatePet: onUpdatePet,
                    onUpdatePetSound: onUpdatePetSound,
                    onUpdatePetLanguage: onUpdatePetLanguage,
                    onUpdatePetDesk: onUpdatePetDesk,
                    onRemovePet: onRemovePet,
                    onAddPet: onAddPet,
                    canAddMorePets: canAddMorePets(),
                    desktopAwarenessEnabled: desktopAwarenessEnabled(),
                    desktopAwarenessRules: desktopAwarenessRules(),
                    onSetDesktopAwarenessEnabled: onSetDesktopAwarenessEnabled,
                    onSaveDesktopAwarenessRules: onSaveDesktopAwarenessRules,
                    soundEnabled: soundEnabled(),
                    soundVolume: soundVolume(),
                    onSetSoundEnabled: onSetSoundEnabled,
                    onSetSoundVolume: onSetSoundVolume,
                    weatherAwarenessEnabled: weatherAwarenessEnabled(),
                    currentWeatherSummary: currentWeatherSummary(),
                    onSetWeatherAwarenessEnabled: onSetWeatherAwarenessEnabled,
                    weatherLatitude: weatherLatitude(),
                    weatherLongitude: weatherLongitude(),
                    onSaveWeatherLocation: onSaveWeatherLocation,
                    weatherRefreshMinutes: weatherRefreshMinutes(),
                    onSetWeatherRefreshInterval: onSetWeatherRefreshInterval,
                    onCreatePlugin: onCreatePlugin,
                    onDeletePlugin: onDeletePlugin,
                    onRevealPluginInFinder: onRevealPluginInFinder,
                    onReloadPlugins: onReloadPlugins,
                    onResetLanguage: onResetLanguage,
                    onResetAttributes: onResetAttributes,
                    onResetAll: onResetAll,
                    chatWindowTranslucencyEnabled: chatWindowTranslucencyEnabled(),
                    chatWindowOpacity: chatWindowOpacity(),
                    onSaveChatAppearance: { [weak self] enabled, opacity in
                        self?.saveAndApplyChatAppearance(enabled: enabled, opacity: opacity)
                    },
                    storageSummary: storageSummary,
                    onRefreshStorage: onRefreshStorage,
                    onMaintainStorage: onMaintainStorage,
                    onRequestAccessibility: onRequestAccessibility
                )
            )
        }
        displayContentView(settingsContentView)
        orderFrontWindow(selecting: .vitapetSettings)
    }

    public func showSpritePackCreator(initialFrames: [String: [URL]] = [:]) {
        window?.title = L10n.spritePackCreatorTitle
        let contentView = NSHostingView(
            rootView: SpritePackCreatorView(
                initialFrames: initialFrames,
                onBuild: { [weak self] name, frames in
                    guard let self else {
                        return nil
                    }
                    let error = await onBuildSpritePack(name, frames)
                    if error == nil {
                        invalidateSettingsSurface()
                    }
                    return error
                },
                onDismiss: { [weak self] in
                    self?.showSettings()
                }
            )
        )
        displayContentView(contentView)
        orderFrontWindow(selecting: .vitapetSettings)
    }

    public func showActivityLog() {
        window?.title = "VitaPet"
        let contentView = NSHostingView(rootView: NavigationStack {
            ActivityLogView(activityLogViewModel: activityLogViewModel)
        })
        displayContentView(contentView)
        orderFrontWindow(selecting: .vitapetActivity)
    }

    public func showStatistics() {
        window?.title = "VitaPet"
        let contentView = NSHostingView(rootView: NavigationStack {
            StatisticsView(statisticsViewModel: statisticsViewModel)
        })
        displayContentView(contentView)
        orderFrontWindow(selecting: .vitapetStatistics)
    }

    public func configureSpritePackManagement(
        loadSpritePackItems: @escaping @MainActor () -> [SpritePackDisplayItem],
        selectedSpritePackID: @escaping @MainActor () -> String,
        onSelectSpritePack: @escaping @MainActor (String) -> Void,
        onImportPack: @escaping @MainActor () async -> String?,
        onExportPack: @escaping @MainActor (String) async -> String?,
        onDeletePack: @escaping @MainActor (String) async -> String?,
        onRevealInFinder: @escaping @MainActor (String) -> Void,
        onCreateTemplate: @escaping @MainActor () async -> String?
    ) {
        self.loadSpritePackItems = loadSpritePackItems
        self.selectedSpritePackID = selectedSpritePackID
        self.onSelectSpritePack = onSelectSpritePack
        self.onImportPack = onImportPack
        self.onExportPack = onExportPack
        self.onDeletePack = onDeletePack
        self.onRevealInFinder = onRevealInFinder
        self.onCreateTemplate = onCreateTemplate
        invalidateSettingsSurface()
    }

    public func configureSpritePackSettings(
        loadSpritePacks: @escaping @MainActor () -> [SpritePackOption],
        selectedSpritePackID: @escaping @MainActor () -> String,
        onSelectSpritePack: @escaping @MainActor (String) -> Void
    ) {
        self.loadSpritePackItems = {
            loadSpritePacks().map { option in
                SpritePackDisplayItem(
                    id: option.id,
                    name: option.name,
                    directory: URL(fileURLWithPath: "/"),
                    stateCount: 0,
                    totalFrameCount: 0,
                    isBuiltIn: option.id == "default"
                )
            }
        }
        self.selectedSpritePackID = selectedSpritePackID
        self.onSelectSpritePack = onSelectSpritePack
        self.onImportPack = { nil }
        self.onExportPack = { _ in nil }
        self.onDeletePack = { _ in nil }
        self.onRevealInFinder = { _ in }
        self.onCreateTemplate = { nil }
        invalidateSettingsSurface()
    }

    public func configureSpritePackCreator(
        onBuild: @escaping @MainActor (String, [String: [URL]]) async -> String?
    ) {
        self.onBuildSpritePack = onBuild
        invalidateSettingsSurface()
    }

    public func configureAISettings(
        aiEndpoint: @escaping @MainActor () -> String,
        aiBackend: @escaping @MainActor () -> AIEngine.AIBackend,
        aiModel: @escaping @MainActor () -> String,
        openAIApiKey: @escaping @MainActor () -> String = { "" },
        mcpServersJSON: @escaping @MainActor () -> String = { "" },
        aiSystemPrompt: @escaping @MainActor () -> String,
        memoryWorkerEnabled: @escaping @MainActor () -> Bool = { false },
        memoryWorkerEndpoint: @escaping @MainActor () -> String = { "https://memory.example.com" },
        memoryWorkerAuthMode: @escaping @MainActor () -> String = { "signed" },
        memoryWorkerSecret: @escaping @MainActor () -> String = { "" },
        memoryWorkerScope: @escaping @MainActor () -> String = { "general" },
        memoryWorkerQueryLimit: @escaping @MainActor () -> Int = { 50 },
        aiStatus: @escaping @MainActor () -> AIEngineStatus,
        onTestConnection: @escaping @MainActor () -> Void = {},
        onTestAIMemoryConnection: @escaping @MainActor () async -> String? = { nil },
        onTestAIMemoryWrite: @escaping @MainActor () async -> String? = { nil },
        onSaveAIConfig: @escaping @MainActor (String, String, String, AIEngine.AIBackend, String, String) -> String? = { _, _, _, _, _, _ in nil },
        onSaveAIMemoryConfig: @escaping @MainActor (Bool, String, String, String, String, Int) -> Void = { _, _, _, _, _, _ in }
    ) {
        self.aiEndpoint = aiEndpoint
        self.aiBackend = aiBackend
        self.aiModel = aiModel
        self.openAIApiKey = openAIApiKey
        self.mcpServersJSON = mcpServersJSON
        self.aiSystemPrompt = aiSystemPrompt
        self.memoryWorkerEnabled = memoryWorkerEnabled
        self.memoryWorkerEndpoint = memoryWorkerEndpoint
        self.memoryWorkerAuthMode = memoryWorkerAuthMode
        self.memoryWorkerSecret = memoryWorkerSecret
        self.memoryWorkerScope = memoryWorkerScope
        self.memoryWorkerQueryLimit = memoryWorkerQueryLimit
        self.aiStatus = aiStatus
        self.onTestConnection = onTestConnection
        self.onTestAIMemoryConnection = onTestAIMemoryConnection
        self.onTestAIMemoryWrite = onTestAIMemoryWrite
        self.onSaveAIConfig = onSaveAIConfig
        self.onSaveAIMemoryConfig = onSaveAIMemoryConfig
        invalidateSettingsSurface()
    }

    public func configureNotificationSettings(
        githubToken: @escaping @MainActor () -> String,
        webhookEnabled: @escaping @MainActor () -> Bool,
        webhookPort: @escaping @MainActor () -> Int,
        webhookSecret: @escaping @MainActor () -> String,
        onSaveNotificationConfig: @escaping @MainActor (String, Bool, Int, String) -> Void
    ) {
        self.githubToken = githubToken
        self.webhookEnabled = webhookEnabled
        self.webhookPort = webhookPort
        self.webhookSecret = webhookSecret
        self.onSaveNotificationConfig = onSaveNotificationConfig
        invalidateSettingsSurface()
    }

    public func configureChatAppearance(
        translucencyEnabled: @escaping @MainActor () -> Bool,
        opacity: @escaping @MainActor () -> Double,
        onSave: @escaping @MainActor (Bool, Double) -> Void
    ) {
        self.chatWindowTranslucencyEnabled = translucencyEnabled
        self.chatWindowOpacity = opacity
        self.onSaveChatAppearance = onSave
        invalidateSettingsSurface()
        applyChatWindowAppearance()
    }

    public func configureStorageManagement(
        summary: @escaping @MainActor () -> String,
        onRefresh: @escaping @MainActor () async -> String,
        onMaintain: @escaping @MainActor () async -> String
    ) {
        storageSummary = summary
        onRefreshStorage = onRefresh
        onMaintainStorage = onMaintain
        invalidateSettingsSurface()
    }

    public func configurePetManagement(
        petProfiles: @escaping @MainActor () -> [PetProfileItem],
        onUpdatePet: @escaping @MainActor (UUID, String, String, Double, String, String, String, String) -> Void,
        onUpdatePetSound: @escaping @MainActor (UUID, Bool?, Float?) -> Void = { _, _, _ in },
        onUpdatePetLanguage: @escaping @MainActor (UUID, [String: [String]]?) -> String? = { _, _ in nil },
        onUpdatePetDesk: @escaping @MainActor (UUID, String, Bool, Bool, String) -> Void = { _, _, _, _, _ in },
        onRemovePet: @escaping @MainActor (UUID) -> Void,
        onAddPet: @escaping @MainActor () -> Void,
        canAddMorePets: @escaping @MainActor () -> Bool
    ) {
        self.petProfiles = petProfiles
        self.onUpdatePet = onUpdatePet
        self.onUpdatePetSound = onUpdatePetSound
        self.onUpdatePetLanguage = onUpdatePetLanguage
        self.onUpdatePetDesk = onUpdatePetDesk
        self.onRemovePet = onRemovePet
        self.onAddPet = onAddPet
        self.canAddMorePets = canAddMorePets
        invalidateSettingsSurface()
    }

    public func configureResetCallbacks(
        onResetLanguage: @escaping @MainActor (UUID) -> Void,
        onResetAttributes: @escaping @MainActor (UUID) -> Void,
        onResetAll: @escaping @MainActor (UUID) -> Void
    ) {
        self.onResetLanguage = onResetLanguage
        self.onResetAttributes = onResetAttributes
        self.onResetAll = onResetAll
        invalidateSettingsSurface()
    }

    public func configurePermissionSettings(
        onRequestAccessibility: @escaping @MainActor () -> Void
    ) {
        self.onRequestAccessibility = onRequestAccessibility
        invalidateSettingsSurface()
    }

    public func configureDesktopAwarenessSettings(
        isEnabled: @escaping @MainActor () -> Bool,
        rules: @escaping @MainActor () -> [AppBehaviorRule],
        onSetEnabled: @escaping @MainActor (Bool) -> Void,
        onSaveRules: @escaping @MainActor ([AppBehaviorRule]) -> String?
    ) {
        self.desktopAwarenessEnabled = isEnabled
        self.desktopAwarenessRules = rules
        self.onSetDesktopAwarenessEnabled = onSetEnabled
        self.onSaveDesktopAwarenessRules = onSaveRules
        invalidateSettingsSurface()
    }

    public func configureWeatherSettings(
        isEnabled: @escaping @MainActor () -> Bool,
        currentSummary: @escaping @MainActor () -> String?,
        onSetEnabled: @escaping @MainActor (Bool) -> Void,
        latitude: @escaping @MainActor () -> Double? = { nil },
        longitude: @escaping @MainActor () -> Double? = { nil },
        onSaveLocation: @escaping @MainActor (Double?, Double?) -> Void = { _, _ in }
    ) {
        self.weatherAwarenessEnabled = isEnabled
        self.currentWeatherSummary = currentSummary
        self.onSetWeatherAwarenessEnabled = onSetEnabled
        self.weatherLatitude = latitude
        self.weatherLongitude = longitude
        self.onSaveWeatherLocation = onSaveLocation
        invalidateSettingsSurface()
    }

    public func configureSoundSettings(
        soundEnabled: @escaping @MainActor () -> Bool,
        soundVolume: @escaping @MainActor () -> Double,
        onSetSoundEnabled: @escaping @MainActor (Bool) -> Void,
        onSetSoundVolume: @escaping @MainActor (Float) -> Void
    ) {
        self.soundEnabled = soundEnabled
        self.soundVolume = soundVolume
        self.onSetSoundEnabled = onSetSoundEnabled
        self.onSetSoundVolume = onSetSoundVolume
        invalidateSettingsSurface()
    }

    public func configureWeatherRefresh(
        refreshMinutes: @escaping @MainActor () -> Int,
        onSetInterval: @escaping @MainActor (Double) -> Void
    ) {
        self.weatherRefreshMinutes = refreshMinutes
        self.onSetWeatherRefreshInterval = onSetInterval
        invalidateSettingsSurface()
    }

    public func configureChatConversations(
        listAvailablePets: @escaping @MainActor () -> [(id: UUID, name: String)],
        onDeleteConversation: @escaping @MainActor (String) -> Void,
        onUpdateConversationParticipants: @escaping @MainActor (String, [UUID]) -> Void = { _, _ in }
    ) {
        self.listAvailablePets = listAvailablePets
        self.onDeleteConversation = onDeleteConversation
        self.onUpdateConversationParticipants = onUpdateConversationParticipants
        chatViewModel.onDeleteConversation = onDeleteConversation
        invalidateSettingsSurface()
    }

    public func removePetConversations(petId: UUID) {
        chatViewModel.deleteConversation("single_\(petId.uuidString)")

        let affectedGroups = chatViewModel.conversations.filter { conversation in
            conversation.type == .group && conversation.participantIds.contains(petId)
        }

        for conversation in affectedGroups {
            let remainingParticipants = conversation.participantIds.filter { $0 != petId }
            if remainingParticipants.count <= 1 {
                chatViewModel.deleteConversation(conversation.id)
                continue
            }

            chatViewModel.updateConversation(
                ConversationThread(
                    id: conversation.id,
                    type: conversation.type,
                    participantIds: remainingParticipants,
                    title: conversation.title,
                    lastMessage: conversation.lastMessage,
                    lastTimestamp: conversation.lastTimestamp,
                    unreadCount: conversation.unreadCount
                )
            )
            onUpdateConversationParticipants(conversation.id, remainingParticipants)
        }
    }

    public func configureStatistics(
        loadMoodHistory: @escaping @Sendable (String?, Int) async throws -> [(timestamp: Date, happiness: Int, petName: String)],
        loadBehaviorCounts: @escaping @Sendable (Int) async throws -> [(state: String, count: Int, petName: String)],
        loadDailyInteractions: @escaping @Sendable (Int) async throws -> [(date: String, clicks: Int, interactions: Int, games: Int)]
    ) {
        statisticsViewModel.configure(
            loadMoodHistory: loadMoodHistory,
            loadBehaviorCounts: loadBehaviorCounts,
            loadDailyInteractions: loadDailyInteractions
        )
    }

    public func configurePluginCreation(
        onDeletePlugin: @escaping @MainActor (String) async -> String? = { _ in nil },
        onRevealPluginInFinder: @escaping @MainActor (String) -> Void = { _ in },
        onReloadPlugins: @escaping @MainActor () async -> String? = { nil },
        onCreatePlugin: @escaping @MainActor (String, String, String) async -> String?
    ) {
        self.onDeletePlugin = onDeletePlugin
        self.onRevealPluginInFinder = onRevealPluginInFinder
        self.onReloadPlugins = onReloadPlugins
        self.onCreatePlugin = onCreatePlugin
        invalidateSettingsSurface()
    }

    private func invalidateSettingsSurface() {
        settingsSurfaceRevision.advance()
        settingsHostingSurface.invalidate()
    }

    private func configureToolbar() {
        guard let window, window.toolbar == nil else {
            return
        }

        let toolbar = NSToolbar(identifier: "VitaPet.Window")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.selectedItemIdentifier = .vitapetChat
        window.toolbar = toolbar
    }

    private func orderFrontWindow(selecting toolbarItem: NSToolbarItem.Identifier) {
        window?.toolbar?.selectedItemIdentifier = toolbarItem
        applyChatWindowAppearance()
        ensureWindowIsOnScreen()
        window?.level = .floating
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.window?.level = .normal
        }
    }

    private func ensureWindowIsOnScreen() {
        guard let window else {
            return
        }

        let frame = window.frame
        let isVisible = NSScreen.screens.contains { screen in
            screen.visibleFrame.intersects(frame)
        }
        if !isVisible {
            window.center()
        }
    }

    @objc
    private func toolbarShowHome() {
        showCompanionHome()
    }

    @objc
    private func toolbarShowChat() {
        showChat()
    }

    @objc
    private func toolbarShowSettings() {
        showSettings()
    }

    @objc
    private func toolbarShowActivityLog() {
        showActivityLog()
    }

    @objc
    private func toolbarShowStatistics() {
        showStatistics()
    }

    private func makeToolbarItem(
        identifier: NSToolbarItem.Identifier,
        title: String,
        symbolName: String,
        action: Selector
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = title
        item.paletteLabel = title
        item.toolTip = title
        item.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        item.target = self
        item.action = action
        item.isBordered = true
        return item
    }

    private func displayContentView(_ contentView: NSView) {
        guard contentView.superview !== contentContainer else {
            return
        }

        for displayedView in contentContainer.subviews {
            displayedView.removeFromSuperview()
        }
        contentView.frame = contentContainer.bounds
        contentView.autoresizingMask = [.width, .height]
        contentContainer.addSubview(contentView)
    }

    private func currentChatAppearanceSettings() -> ChatAppearanceSettings {
        ChatAppearanceSettings(
            translucencyEnabled: chatWindowTranslucencyEnabled(),
            opacity: chatWindowOpacity()
        )
    }

    private func saveAndApplyChatAppearance(enabled: Bool, opacity: Double) {
        let settings = ChatAppearanceSettings(
            translucencyEnabled: enabled,
            opacity: opacity
        )
        onSaveChatAppearance(settings.translucencyEnabled, settings.opacity)
        invalidateSettingsSurface()
        applyChatWindowAppearance(
            enabled: settings.translucencyEnabled,
            opacity: settings.opacity
        )
    }

    private func applyChatWindowAppearance() {
        let settings = currentChatAppearanceSettings()
        applyChatWindowAppearance(enabled: settings.translucencyEnabled, opacity: settings.opacity)
    }

    private func applyChatWindowAppearance(enabled: Bool, opacity: Double) {
        guard let window else {
            return
        }

        if enabled {
            window.alphaValue = Self.normalizedChatWindowOpacity(opacity)
            window.isOpaque = false
            window.backgroundColor = .clear
        } else {
            window.alphaValue = 1.0
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
        }
    }

    private static func normalizedChatWindowOpacity(_ value: Double) -> Double {
        ChatAppearanceSettings.normalizedOpacity(value)
    }
}

extension ChatWindowController: NSToolbarDelegate {
    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.vitapetHome, .vitapetChat, .vitapetSettings, .vitapetActivity, .vitapetStatistics]
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    public func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch itemIdentifier {
        case .vitapetHome:
            return makeToolbarItem(
                identifier: itemIdentifier,
                title: L10n.tr("home.title"),
                symbolName: "house",
                action: #selector(toolbarShowHome)
            )
        case .vitapetChat:
            return makeToolbarItem(
                identifier: itemIdentifier,
                title: L10n.menuChat,
                symbolName: "bubble.left",
                action: #selector(toolbarShowChat)
            )
        case .vitapetSettings:
            return makeToolbarItem(
                identifier: itemIdentifier,
                title: L10n.menuSettings,
                symbolName: "gearshape",
                action: #selector(toolbarShowSettings)
            )
        case .vitapetActivity:
            return makeToolbarItem(
                identifier: itemIdentifier,
                title: L10n.menuActivityLog,
                symbolName: "list.bullet.rectangle",
                action: #selector(toolbarShowActivityLog)
            )
        case .vitapetStatistics:
            return makeToolbarItem(
                identifier: itemIdentifier,
                title: L10n.menuStatistics,
                symbolName: "chart.bar",
                action: #selector(toolbarShowStatistics)
            )
        default:
            return nil
        }
    }
}

private extension NSToolbarItem.Identifier {
    static let vitapetHome = NSToolbarItem.Identifier("vitapet.home")
    static let vitapetChat = NSToolbarItem.Identifier("vitapet.chat")
    static let vitapetSettings = NSToolbarItem.Identifier("vitapet.settings")
    static let vitapetActivity = NSToolbarItem.Identifier("vitapet.activity")
    static let vitapetStatistics = NSToolbarItem.Identifier("vitapet.statistics")
}
