import AppKit
import ApplicationServices
import EventBus
import Foundation
import AIEngine
import Localization
import RenderEngine
import SwiftUI

public struct SpritePackOption: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct SpritePackDisplayItem: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let directory: URL
    public let stateCount: Int
    public let totalFrameCount: Int
    public let isBuiltIn: Bool

    public init(id: String, name: String, directory: URL, stateCount: Int, totalFrameCount: Int, isBuiltIn: Bool) {
        self.id = id
        self.name = name
        self.directory = directory
        self.stateCount = stateCount
        self.totalFrameCount = totalFrameCount
        self.isBuiltIn = isBuiltIn
    }
}

public struct PetProfileItem: Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var spritePack: String
    public var size: Double
    public var gender: String
    public var age: String
    public var personality: String
    public var hobbies: String
    public var customLanguage: [String: [String]]?
    public var soundEnabled: Bool?
    public var soundVolume: Float?
    public var keyboardLayout: String?
    public var keyboardFacing: String?
    public var headset: Bool?
    public var collar: String?

    public init(
        id: UUID,
        name: String,
        spritePack: String,
        size: Double,
        gender: String,
        age: String,
        personality: String,
        hobbies: String,
        customLanguage: [String: [String]]? = nil,
        soundEnabled: Bool? = nil,
        soundVolume: Float? = nil,
        keyboardLayout: String? = nil,
        keyboardFacing: String? = nil,
        headset: Bool? = nil,
        collar: String? = nil
    ) {
        self.id = id
        self.name = name
        self.spritePack = spritePack
        self.size = size
        self.gender = gender
        self.age = age
        self.personality = personality
        self.hobbies = hobbies
        self.customLanguage = customLanguage
        self.soundEnabled = soundEnabled
        self.soundVolume = soundVolume
        self.keyboardLayout = keyboardLayout
        self.keyboardFacing = keyboardFacing
        self.headset = headset
        self.collar = collar
    }
}

/// The appearance picker lists every pack; the six keyboard-cat coats are packs of their own.
enum PetAppearanceChoice: Hashable {
    case pack(String)

    var packID: String { id }

    private var id: String {
        switch self {
        case .pack(let id): return id
        }
    }

    init(packID: String, skin: String?) { self = .pack(packID) }

    var label: String { id }
}

public enum CapabilityItemStatus: Sendable {
    case active
    case needsPermission
    case inactive
}

public struct CapabilityItem: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public var status: CapabilityItemStatus
    public var isEnabled: Bool

    public init(
        id: String,
        name: String,
        description: String,
        status: CapabilityItemStatus,
        isEnabled: Bool
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.status = status
        self.isEnabled = isEnabled
    }
}

private enum PluginTemplateOption: String, CaseIterable, Identifiable {
    case blank
    case fileWatch
    case appSwitch
    case timer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blank:
            return L10n.tr("settings.template.blank")
        case .fileWatch:
            return L10n.tr("settings.template.file_watch")
        case .appSwitch:
            return L10n.tr("settings.template.app_switch")
        case .timer:
            return L10n.tr("settings.template.timer")
        }
    }
}

enum MCPSettingsSummary {
    static let placeholderJSON = "{\n  \"mcpServers\": {\n    \"filesystem\": {\n      \"type\": \"stdio\",\n      \"command\": \"npx\",\n      \"args\": [\"-y\", \"@modelcontextprotocol/server-filesystem\", \"/Users/me/Desktop\"]\n    }\n  }\n}"

    static func validationError(for json: String) -> String? {
        if case .invalid(let message) = validationState(for: json) {
            return message
        }
        return nil
    }

    private static func trimmed(_ json: String) -> String {
        json.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func validationState(for json: String) -> ValidationState {
        let trimmedJSON = trimmed(json)
        guard !trimmedJSON.isEmpty else {
            return .empty
        }

        do {
            _ = try MCPServerConfiguration.decodeList(from: trimmedJSON)
            return .valid
        } catch {
            return .invalid(error.localizedDescription)
        }
    }

    private enum ValidationState {
        case empty
        case valid
        case invalid(String)
    }
}

private struct SettingsSearchResults {
    let visibleSections: Set<SettingsSectionID>
    let petIndices: [Int]
    let spritePackIndices: [Int]
    let desktopRuleIndices: [Int]
    let pluginIndices: [Int]
    let capabilityIndices: [Int]
}

@MainActor
public struct SettingsView: View {
    @State private var capabilityItems: [CapabilityItem]
    @State private var pluginSettingsViewModel: PluginSettingsViewModel
    @State private var petProfiles: [PetProfileItem]
    @State private var editingPetID: UUID?
    @State private var editName: String = ""
    @State private var editAppearance: PetAppearanceChoice = .pack("default")
    @State private var editSize: Double = 96
    @State private var editKeyboardLayout: String = "full"
    @State private var editKeyboardFacing: String = "cat"
    @State private var editHeadset: Bool = false
    @State private var editCollar: String = "none"
    @State private var editGender: String = "neutral"
    @State private var editAge: String = ""
    @State private var editPersonality: String = ""
    @State private var editHobbies: String = ""
    @State private var editUsesCustomSound: Bool = false
    @State private var editSoundEnabled: Bool = false
    @State private var editSoundVolume: Double = 0.5
    @State private var editBasicExpanded: Bool = true
    @State private var editLanguageExpanded: Bool = false
    @State private var editSoundExpanded: Bool = false
    @State private var editResetExpanded: Bool = false
    @State private var showRemoveConfirm = false
    @State private var pendingRemoveID: UUID?
    @State private var showResetLanguageConfirm = false
    @State private var showResetAttributesConfirm = false
    @State private var showResetAllConfirm = false
    @State private var pendingResetPetID: UUID?
    @State private var selectedSpritePackID: String
    @State private var ollamaEndpoint: String
    @State private var aiBackend: AIEngine.AIBackend
    @State private var ollamaModel: String
    @State private var openAIApiKey: String
    @State private var mcpServersJSON: String
    @State private var showAIAdvancedEditor = false
    @State private var aiSystemPrompt: String
    @State private var memoryWorkerEnabled: Bool
    @State private var memoryWorkerEndpoint: String
    @State private var memoryWorkerAuthMode: String
    @State private var memoryWorkerSecret: String
    @State private var memoryWorkerScope: String
    @State private var memoryWorkerQueryLimit: Int
    @State private var memoryWorkerConnectionMessage: String?
    @State private var memoryWorkerConnectionFailed: Bool
    @State private var memoryWorkerWriteMessage: String?
    @State private var memoryWorkerWriteFailed: Bool
    @State private var liveAIStatus: AIEngineStatus
    @State private var githubToken: String
    @State private var webhookEnabled: Bool
    @State private var webhookPort: Int
    @State private var webhookSecret: String
    @State private var chatWindowTranslucencyEnabled: Bool
    @State private var chatWindowOpacity: Double
    @State private var errorMessage: String?
    @State private var showError: Bool
    @State private var showDeleteConfirm: Bool
    @State private var pendingDeleteID: String?
    @State private var desktopAwarenessEnabled: Bool
    @State private var desktopAwarenessRules: [EditableDesktopAwarenessRule]
    @State private var expandedDesktopRuleIDs: Set<UUID>
    @State private var desktopAwarenessStatusMessage: String?
    @State private var soundEnabled: Bool
    @State private var soundVolume: Double
    @State private var weatherAwarenessEnabled: Bool
    @State private var weatherLatitude: String
    @State private var weatherLongitude: String
    @State private var weatherRefreshMinutes: Int
    @State private var showPluginCreator = false
    @State private var newPluginName = ""
    @State private var newPluginDescription = ""
    @State private var selectedPluginTemplate = PluginTemplateOption.blank
    @State private var editingPluginID: String?
    @State private var showPluginDeleteConfirm = false
    @State private var pendingPluginDeleteID: String?
    // Persisted so reopening 设置 returns to the last-edited category.
    @AppStorage("settings.scope") private var settingsScope: SettingsScope = .initial
    @State private var settingsSearchText: String = ""
    @State private var pendingAIConfigSaveTask: Task<Void, Never>?
    @State private var aiConfigIsDirty = false
    @State private var aiConfigSaveError: String?
    @State private var pendingAIMemorySaveTask: Task<Void, Never>?
    @State private var pendingNotificationSaveTask: Task<Void, Never>?
    @State private var pendingPetSoundSaveTask: Task<Void, Never>?
    @State private var pendingPetSoundPetID: UUID?
    @State private var accessibilityGranted = false
    private let onSaveWeatherLocation: @MainActor (Double?, Double?) -> Void
    private let onSetWeatherRefreshInterval: @MainActor (Double) -> Void
    private let spritePackItems: [SpritePackDisplayItem]
    private let onSelectSpritePack: @MainActor (String) -> Void
    private let onImportPack: @MainActor () async -> String?
    private let onExportPack: @MainActor (String) async -> String?
    private let onDeletePack: @MainActor (String) async -> String?
    private let onRevealInFinder: @MainActor (String) -> Void
    private let onCreateTemplate: @MainActor () async -> String?
    private let loadPetProfiles: @MainActor () -> [PetProfileItem]
    private let aiStatusProvider: @MainActor () -> AIEngineStatus
    private let onTestConnection: @MainActor () -> Void
    private let onTestAIMemoryConnection: @MainActor () async -> String?
    private let onTestAIMemoryWrite: @MainActor () async -> String?
    private let onSaveAIConfig: @MainActor (String, String, String, AIEngine.AIBackend, String, String) -> String?
    private let onSaveAIMemoryConfig: @MainActor (Bool, String, String, String, String, Int) -> Void
    private let onSaveNotificationConfig: @MainActor (String, Bool, Int, String) -> Void
    private let onSaveChatAppearance: @MainActor (Bool, Double) -> Void
    private let storageSummary: @MainActor () -> String
    private let onRefreshStorage: @MainActor () async -> String
    private let onMaintainStorage: @MainActor () async -> String
    private let onUpdatePet: @MainActor (UUID, String, String, Double, String, String, String, String) -> Void
    private let onUpdatePetSound: @MainActor (UUID, Bool?, Float?) -> Void
    private let onUpdatePetLanguage: @MainActor (UUID, [String: [String]]?) -> String?
    private let onUpdatePetDesk: @MainActor (UUID, String, Bool, Bool, String) -> Void
    private let onRemovePet: @MainActor (UUID) -> Void
    private let onAddPet: @MainActor () -> Void
    private let canAddMorePets: Bool
    private let onSetDesktopAwarenessEnabled: @MainActor (Bool) -> Void
    private let onSaveDesktopAwarenessRules: @MainActor ([AppBehaviorRule]) -> String?
    private let onSetSoundEnabled: @MainActor (Bool) -> Void
    private let onSetSoundVolume: @MainActor (Float) -> Void
    private let currentWeatherSummary: String?
    private let onSetWeatherAwarenessEnabled: @MainActor (Bool) -> Void
    private let onCreatePlugin: @MainActor (String, String, String) async -> String?
    private let onDeletePlugin: @MainActor (String) async -> String?
    private let onRevealPluginInFinder: @MainActor (String) -> Void
    private let onReloadPlugins: @MainActor () async -> String?
    private let onResetLanguage: (@MainActor (UUID) -> Void)?
    private let onResetAttributes: (@MainActor (UUID) -> Void)?
    private let onResetAll: (@MainActor (UUID) -> Void)?
    private let onRequestAccessibility: @MainActor () -> Void

    public init(
        pluginSettingsViewModel: PluginSettingsViewModel = PluginSettingsViewModel(loadPlugins: { [] }, setEnabled: { _, _ in }),
        petProfiles: [PetProfileItem] = [],
        loadPetProfiles: @escaping @MainActor () -> [PetProfileItem] = { [] },
        spritePackItems: [SpritePackDisplayItem] = [],
        selectedSpritePackID: String = "default",
        onSelectSpritePack: @escaping @MainActor (String) -> Void = { _ in },
        onImportPack: @escaping @MainActor () async -> String? = { nil },
        onExportPack: @escaping @MainActor (String) async -> String? = { _ in nil },
        onDeletePack: @escaping @MainActor (String) async -> String? = { _ in nil },
        onRevealInFinder: @escaping @MainActor (String) -> Void = { _ in },
        onCreateTemplate: @escaping @MainActor () async -> String? = { nil },
        ollamaEndpoint: String = "http://localhost:11434",
        aiBackend: AIEngine.AIBackend = .ollama,
        ollamaModel: String = "llama3.2",
        openAIApiKey: String = "",
        mcpServersJSON: String = "",
        aiSystemPrompt: String = "",
        memoryWorkerEnabled: Bool = false,
        memoryWorkerEndpoint: String = "https://memory.example.com",
        memoryWorkerAuthMode: String = "signed",
        memoryWorkerSecret: String = "",
        memoryWorkerScope: String = "general",
        memoryWorkerQueryLimit: Int = 50,
        githubToken: String = "",
        webhookEnabled: Bool = false,
        webhookPort: Int = 19280,
        webhookSecret: String = "",
        aiStatus: AIEngineStatus = .notConfigured,
        aiStatusProvider: @escaping @MainActor () -> AIEngineStatus = { .notConfigured },
        onTestConnection: @escaping @MainActor () -> Void = {},
        onTestAIMemoryConnection: @escaping @MainActor () async -> String? = { nil },
        onTestAIMemoryWrite: @escaping @MainActor () async -> String? = { nil },
        onSaveAIConfig: @escaping @MainActor (String, String, String, AIEngine.AIBackend, String, String) -> String? = { _, _, _, _, _, _ in nil },
        onSaveAIMemoryConfig: @escaping @MainActor (Bool, String, String, String, String, Int) -> Void = { _, _, _, _, _, _ in },
        onSaveNotificationConfig: @escaping @MainActor (String, Bool, Int, String) -> Void = { _, _, _, _ in },
        onUpdatePet: @escaping @MainActor (UUID, String, String, Double, String, String, String, String) -> Void = { _, _, _, _, _, _, _, _ in },
        onUpdatePetSound: @escaping @MainActor (UUID, Bool?, Float?) -> Void = { _, _, _ in },
        onUpdatePetLanguage: @escaping @MainActor (UUID, [String: [String]]?) -> String? = { _, _ in nil },
        onUpdatePetDesk: @escaping @MainActor (UUID, String, Bool, Bool, String) -> Void = { _, _, _, _, _ in },
        onRemovePet: @escaping @MainActor (UUID) -> Void = { _ in },
        onAddPet: @escaping @MainActor () -> Void = {},
        canAddMorePets: Bool = true,
        desktopAwarenessEnabled: Bool = true,
        desktopAwarenessRules: [AppBehaviorRule] = [],
        onSetDesktopAwarenessEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        onSaveDesktopAwarenessRules: @escaping @MainActor ([AppBehaviorRule]) -> String? = { _ in nil },
        soundEnabled: Bool = false,
        soundVolume: Double = 0.5,
        onSetSoundEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        onSetSoundVolume: @escaping @MainActor (Float) -> Void = { _ in },
        weatherAwarenessEnabled: Bool = true,
        currentWeatherSummary: String? = nil,
        onSetWeatherAwarenessEnabled: @escaping @MainActor (Bool) -> Void = { _ in },
        weatherLatitude: Double? = nil,
        weatherLongitude: Double? = nil,
        onSaveWeatherLocation: @escaping @MainActor (Double?, Double?) -> Void = { _, _ in },
        weatherRefreshMinutes: Int = 120,
        onSetWeatherRefreshInterval: @escaping @MainActor (Double) -> Void = { _ in },
        onCreatePlugin: @escaping @MainActor (String, String, String) async -> String? = { _, _, _ in nil },
        onDeletePlugin: @escaping @MainActor (String) async -> String? = { _ in nil },
        onRevealPluginInFinder: @escaping @MainActor (String) -> Void = { _ in },
        onReloadPlugins: @escaping @MainActor () async -> String? = { nil },
        onResetLanguage: (@MainActor (UUID) -> Void)? = nil,
        onResetAttributes: (@MainActor (UUID) -> Void)? = nil,
        onResetAll: (@MainActor (UUID) -> Void)? = nil,
        chatWindowTranslucencyEnabled: Bool = false,
        chatWindowOpacity: Double = 1.0,
        onSaveChatAppearance: @escaping @MainActor (Bool, Double) -> Void = { _, _ in }
        , storageSummary: @escaping @MainActor () -> String = { L10n.tr("settings.storage.info_unavailable") }
        , onRefreshStorage: @escaping @MainActor () async -> String = { L10n.tr("settings.storage.refreshed") }
        , onMaintainStorage: @escaping @MainActor () async -> String = { L10n.tr("settings.storage.maintenance_unavailable") }
        , onRequestAccessibility: @escaping @MainActor () -> Void = {}
    ) {
        _capabilityItems = State(initialValue: Self.defaultCapabilityItems)
        _pluginSettingsViewModel = State(initialValue: pluginSettingsViewModel)
        _petProfiles = State(initialValue: petProfiles)
        _selectedSpritePackID = State(initialValue: selectedSpritePackID)
        _ollamaEndpoint = State(initialValue: ollamaEndpoint)
        _aiBackend = State(initialValue: aiBackend)
        _ollamaModel = State(initialValue: ollamaModel)
        _openAIApiKey = State(initialValue: openAIApiKey)
        _mcpServersJSON = State(initialValue: mcpServersJSON)
        _aiSystemPrompt = State(initialValue: aiSystemPrompt)
        _memoryWorkerEnabled = State(initialValue: memoryWorkerEnabled)
        _memoryWorkerEndpoint = State(initialValue: memoryWorkerEndpoint)
        _memoryWorkerAuthMode = State(initialValue: memoryWorkerAuthMode)
        _memoryWorkerSecret = State(initialValue: memoryWorkerSecret)
        _memoryWorkerScope = State(initialValue: memoryWorkerScope)
        _memoryWorkerQueryLimit = State(initialValue: max(1, min(100, memoryWorkerQueryLimit)))
        _memoryWorkerConnectionMessage = State(initialValue: nil)
        _memoryWorkerConnectionFailed = State(initialValue: false)
        _memoryWorkerWriteMessage = State(initialValue: nil)
        _memoryWorkerWriteFailed = State(initialValue: false)
        _liveAIStatus = State(initialValue: aiStatus)
        _githubToken = State(initialValue: githubToken)
        _webhookEnabled = State(initialValue: webhookEnabled)
        _webhookPort = State(initialValue: webhookPort)
        _webhookSecret = State(initialValue: webhookSecret)
        _chatWindowTranslucencyEnabled = State(initialValue: chatWindowTranslucencyEnabled)
        _chatWindowOpacity = State(initialValue: Self.normalizedChatWindowOpacity(chatWindowOpacity))
        _errorMessage = State(initialValue: nil)
        _showError = State(initialValue: false)
        _showDeleteConfirm = State(initialValue: false)
        _pendingDeleteID = State(initialValue: nil)
        let editableRules = desktopAwarenessRules.map(EditableDesktopAwarenessRule.init(rule:))
        _desktopAwarenessEnabled = State(initialValue: desktopAwarenessEnabled)
        _desktopAwarenessRules = State(initialValue: editableRules)
        _expandedDesktopRuleIDs = State(initialValue: [])
        _desktopAwarenessStatusMessage = State(initialValue: nil)
        _soundEnabled = State(initialValue: soundEnabled)
        _soundVolume = State(initialValue: soundVolume)
        _weatherAwarenessEnabled = State(initialValue: weatherAwarenessEnabled)
        _weatherLatitude = State(initialValue: weatherLatitude.map { String($0) } ?? "")
        _weatherLongitude = State(initialValue: weatherLongitude.map { String($0) } ?? "")
        _editingPluginID = State(initialValue: nil)
        _showPluginDeleteConfirm = State(initialValue: false)
        _pendingPluginDeleteID = State(initialValue: nil)
        self.onSaveWeatherLocation = onSaveWeatherLocation
        _weatherRefreshMinutes = State(initialValue: weatherRefreshMinutes)
        self.onSetWeatherRefreshInterval = onSetWeatherRefreshInterval
        self.spritePackItems = spritePackItems
        self.onSelectSpritePack = onSelectSpritePack
        self.onImportPack = onImportPack
        self.onExportPack = onExportPack
        self.onDeletePack = onDeletePack
        self.onRevealInFinder = onRevealInFinder
        self.onCreateTemplate = onCreateTemplate
        self.loadPetProfiles = loadPetProfiles
        self.aiStatusProvider = aiStatusProvider
        self.onTestConnection = onTestConnection
        self.onTestAIMemoryConnection = onTestAIMemoryConnection
        self.onTestAIMemoryWrite = onTestAIMemoryWrite
        self.onSaveAIConfig = onSaveAIConfig
        self.onSaveAIMemoryConfig = onSaveAIMemoryConfig
        self.onSaveNotificationConfig = onSaveNotificationConfig
        self.onSaveChatAppearance = onSaveChatAppearance
        self.storageSummary = storageSummary
        self.onRefreshStorage = onRefreshStorage
        self.onMaintainStorage = onMaintainStorage
        self.onRequestAccessibility = onRequestAccessibility
        self.onUpdatePet = onUpdatePet
        self.onUpdatePetSound = onUpdatePetSound
        self.onUpdatePetLanguage = onUpdatePetLanguage
        self.onUpdatePetDesk = onUpdatePetDesk
        self.onRemovePet = onRemovePet
        self.onAddPet = onAddPet
        self.canAddMorePets = canAddMorePets
        self.onSetDesktopAwarenessEnabled = onSetDesktopAwarenessEnabled
        self.onSaveDesktopAwarenessRules = onSaveDesktopAwarenessRules
        self.onSetSoundEnabled = onSetSoundEnabled
        self.onSetSoundVolume = onSetSoundVolume
        self.currentWeatherSummary = currentWeatherSummary
        self.onSetWeatherAwarenessEnabled = onSetWeatherAwarenessEnabled
        self.onCreatePlugin = onCreatePlugin
        self.onDeletePlugin = onDeletePlugin
        self.onRevealPluginInFinder = onRevealPluginInFinder
        self.onReloadPlugins = onReloadPlugins
        self.onResetLanguage = onResetLanguage
        self.onResetAttributes = onResetAttributes
        self.onResetAll = onResetAll
    }

    public var body: some View {
        NavigationSplitView {
            settingsSidebar
        } detail: {
            settingsList
        }
        .frame(minWidth: 720, minHeight: 560)
        // The chat window can be translucent (clear NSWindow background); every
        // page must paint its own base so it never shows the desktop through.
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var settingsSidebar: some View {
        List(selection: $settingsScope) {
            Section {
                ForEach(SettingsScope.allCases) { scope in
                    Label(scope.title, systemImage: scope.symbolName)
                        .tag(scope)
                }
            } header: {
                Text(L10n.tr("settings.module"))
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
    }

    private var settingsList: some View {
        let searchResults = settingsSearchResults

        return List {
            if settingsScope == .all {
                StorageManagementSection(
                    summary: storageSummary(),
                    onRefresh: onRefreshStorage,
                    onMaintain: onMaintainStorage
                )
            }

            // ─── 宠物核心 ───
            if searchResults.visibleSections.contains(.petManagement) {
                let visiblePets = searchResults.petIndices.map { petProfiles[$0] }

                Section(L10n.settingsPetManagement) {
                    if visiblePets.isEmpty {
                        Text(searchKeyword.isEmpty ? L10n.tr("settings.pets.empty") : L10n.tr("settings.pets.no_match"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(visiblePets) { pet in
                    if editingPetID == pet.id {
                        VStack(alignment: .leading, spacing: 12) {
                            collapsibleSection(L10n.tr("settings.pet.basic"), icon: "slider.horizontal.3", isExpanded: $editBasicExpanded) {
                                formRow(L10n.settingsPetManagementName) {
                                    TextField("", text: $editName)
                                        .textFieldStyle(.roundedBorder)
                                }

                                formRow(L10n.settingsPetManagementAppearance) {
                                    Picker("", selection: $editAppearance) {
                                        ForEach(spritePackItems) { item in
                                            Text(item.name).tag(PetAppearanceChoice.pack(item.id))
                                        }
                                    }
                                    .labelsHidden()
                                }

                                formRow(L10n.settingsPetKeyboardLayout) {
                                    Picker("", selection: $editKeyboardLayout) {
                                        Text(L10n.settingsPetKeyboardLayoutCompact).tag("compact")
                                        Text(L10n.settingsPetKeyboardLayoutFull).tag("full")
                                    }
                                    .labelsHidden()
                                }

                                formRow(L10n.settingsPetKeyboardFacing) {
                                    Picker("", selection: $editKeyboardFacing) {
                                        Text(L10n.settingsPetKeyboardFacingCat).tag("cat")
                                        Text(L10n.settingsPetKeyboardFacingViewer).tag("viewer")
                                    }
                                    .labelsHidden()
                                }

                                formRow(L10n.settingsPetHeadset) {
                                    Picker("", selection: $editHeadset) {
                                        Text(L10n.settingsPetHeadsetOff).tag(false)
                                        Text(L10n.settingsPetHeadsetOn).tag(true)
                                    }
                                    .labelsHidden()
                                }

                                formRow(L10n.settingsPetCollar) {
                                    Picker("", selection: $editCollar) {
                                        Text(L10n.settingsPetCollarNone).tag("none")
                                        Text(L10n.settingsPetCollarRed).tag("red")
                                        Text(L10n.settingsPetCollarBlue).tag("blue")
                                        Text(L10n.settingsPetCollarPink).tag("pink")
                                        Text(L10n.settingsPetCollarGreen).tag("green")
                                    }
                                    .labelsHidden()
                                }

                                formRow(L10n.settingsPetManagementSize) {
                                    Slider(value: $editSize, in: 48...128, step: 8)
                                    Text("\(Int(editSize))pt")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 40)
                                }

                                formRow(L10n.settingsPetManagementGender) {
                                    Picker("", selection: $editGender) {
                                        Text(L10n.settingsPetManagementGenderNeutral).tag("neutral")
                                        Text(L10n.settingsPetManagementGenderMale).tag("male")
                                        Text(L10n.settingsPetManagementGenderFemale).tag("female")
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.segmented)
                                }

                                formRow(L10n.settingsPetManagementAge) {
                                    TextField(L10n.settingsPetManagementAgePlaceholder, text: $editAge)
                                        .textFieldStyle(.roundedBorder)
                                }

                                formRow(L10n.settingsPetManagementPersonality) {
                                    TextField(L10n.settingsPetManagementPersonalityPlaceholder, text: $editPersonality)
                                        .textFieldStyle(.roundedBorder)
                                }

                                formRow(L10n.settingsPetManagementHobbies) {
                                    TextField(L10n.settingsPetManagementHobbiesPlaceholder, text: $editHobbies)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }

                            Divider()

                            // ── 气泡文字（可折叠） ──
                            collapsibleSection(L10n.tr("settings.pet.bubbles"), icon: "text.bubble", isExpanded: $editLanguageExpanded) {
                                if let packDirectory = spritePackDirectory(for: editAppearance.packID) {
                                    LanguagePackEditor(
                                        directory: packDirectory,
                                        pet: editingPetLanguageTarget(for: pet),
                                        onSave: onUpdatePetLanguage
                                    ) { message in
                                        errorMessage = message
                                        showError = true
                                    }
                                } else {
                                    Text(L10n.tr("settings.pet.language_missing"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            // ── 音效设置（可折叠，即时保存） ──
                            collapsibleSection(L10n.tr("settings.pet.sound"), icon: "speaker.wave.2", isExpanded: $editSoundExpanded) {
                                Toggle(L10n.tr("settings.pet.sound_custom"), isOn: $editUsesCustomSound)
                                    .onChange(of: editUsesCustomSound) { _, _ in
                                        schedulePetSoundSave(for: pet.id, immediate: true)
                                    }

                                if editUsesCustomSound {
                                    Toggle(L10n.tr("settings.pet.sound_enabled"), isOn: $editSoundEnabled)
                                        .onChange(of: editSoundEnabled) { _, _ in
                                            schedulePetSoundSave(for: pet.id, immediate: true)
                                        }

                                    formRow(L10n.tr("settings.pet.volume")) {
                                        Slider(value: $editSoundVolume, in: 0...1)
                                            .disabled(!editSoundEnabled)
                                            .onChange(of: editSoundVolume) { _, _ in
                                                schedulePetSoundSave(for: pet.id)
                                            }
                                        Text("\(Int(editSoundVolume * 100))%")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 42)
                                    }
                                    .opacity(editSoundEnabled ? 1 : 0.6)
                                } else {
                                    Text(String(format: L10n.tr("settings.pet.follow_global"), soundEnabled ? L10n.tr("settings.pet.sound_on") : L10n.tr("settings.pet.sound_off"), Int(soundVolume * 100)))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            collapsibleSection(L10n.tr("settings.pet.reset"), icon: "arrow.counterclockwise", isExpanded: $editResetExpanded) {
                                HStack(spacing: 10) {
                                    Button(L10n.tr("settings.pet.reset_language")) {
                                        pendingResetPetID = pet.id
                                        showResetLanguageConfirm = true
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(pet.customLanguage == nil)

                                    Button(L10n.tr("settings.pet.reset_attributes")) {
                                        pendingResetPetID = pet.id
                                        showResetAttributesConfirm = true
                                    }
                                    .buttonStyle(.bordered)

                                    Button(L10n.tr("settings.pet.reset_all")) {
                                        pendingResetPetID = pet.id
                                        showResetAllConfirm = true
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.red)
                                }
                            }

                            Divider()

                            HStack(spacing: 12) {
                                Button(L10n.settingsPetManagementCancel) {
                                    pendingPetSoundSaveTask?.cancel()
                                    editingPetID = nil
                                }
                                .buttonStyle(.borderless)

                                Spacer()

                                Button(L10n.settingsPetManagementSave) {
                                    pendingPetSoundSaveTask?.cancel()
                                    let normalizedName = normalizedPetName(editName, fallback: pet.name)
                                    onUpdatePet(
                                        pet.id,
                                        normalizedName,
                                        editAppearance.packID,
                                        editSize,
                                        editGender,
                                        editAge,
                                        editPersonality,
                                        editHobbies
                                    )
                                    onUpdatePetDesk(
                                        pet.id,
                                        editKeyboardLayout,
                                        editKeyboardFacing == "cat",
                                        editHeadset,
                                        editCollar
                                    )
                                    refreshPetProfiles()
                                    editingPetID = nil
                                }
                                .buttonStyle(.borderedProminent)
                                .keyboardShortcut(.defaultAction)
                            }
                        }
                        .padding(.vertical, 4)
                    } else {
                        Button {
                            startEditing(pet)
                        } label: {
                            HStack(spacing: 12) {
                                SpritePackPreviewView(
                                    packDirectory: spritePackItems.first(where: { $0.id == pet.spritePack })?.directory,
                                    previewSize: 40
                                )
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                                )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pet.name)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text("\(appearanceName(for: pet)) · \(Int(pet.size))pt")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if petProfiles.count > 1 {
                                    Button(role: .destructive) {
                                        pendingRemoveID = pet.id
                                        showRemoveConfirm = true
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.red.opacity(0.85))
                                            .frame(width: 24, height: 24)
                                            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(.plain)
                                }

                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.035))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 3)
                    }
                }

                    if canAddMorePets {
                        Button(L10n.settingsPetManagementAdd) {
                            onAddPet()
                            petProfiles = loadPetProfiles()
                        }
                    } else {
                        Text(L10n.settingsPetManagementMaxReached)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .alert(L10n.settingsPetManagementDeleteConfirm, isPresented: $showRemoveConfirm) {
                    Button(L10n.settingsPetManagementDelete, role: .destructive) {
                        let idToRemove = pendingRemoveID
                        pendingRemoveID = nil
                        if let id = idToRemove {
                            onRemovePet(id)
                            if editingPetID == id {
                                editingPetID = nil
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                petProfiles = loadPetProfiles()
                            }
                        }
                    }

                    Button(L10n.settingsPetManagementCancel, role: .cancel) {
                        pendingRemoveID = nil
                    }
                }
                .alert(L10n.tr("settings.pet.reset_language_confirm"), isPresented: $showResetLanguageConfirm) {
                    Button(L10n.tr("settings.common.restore"), role: .destructive) {
                        if let id = pendingResetPetID {
                            onResetLanguage?(id)
                            refreshPetProfiles(reloadEditingPetID: id)
                        }
                        pendingResetPetID = nil
                    }
                    Button(L10n.tr("settings.common.cancel"), role: .cancel) {
                        pendingResetPetID = nil
                    }
                }
                .alert(L10n.tr("settings.pet.reset_attributes_confirm"), isPresented: $showResetAttributesConfirm) {
                    Button(L10n.tr("settings.common.restore"), role: .destructive) {
                        if let id = pendingResetPetID {
                            onResetAttributes?(id)
                            refreshPetProfiles(reloadEditingPetID: id)
                        }
                        pendingResetPetID = nil
                    }
                    Button(L10n.tr("settings.common.cancel"), role: .cancel) {
                        pendingResetPetID = nil
                    }
                }
                .alert(L10n.tr("settings.pet.reset_all_confirm"), isPresented: $showResetAllConfirm) {
                    Button(L10n.tr("settings.pet.reset_all"), role: .destructive) {
                        if let id = pendingResetPetID {
                            onResetAll?(id)
                            refreshPetProfiles(reloadEditingPetID: id)
                        }
                        pendingResetPetID = nil
                    }
                    Button(L10n.tr("settings.common.cancel"), role: .cancel) {
                        pendingResetPetID = nil
                    }
                }
            }

            if searchResults.visibleSections.contains(.spritePacks) {
                let visibleSpritePackItems = searchResults.spritePackIndices.map { spritePackItems[$0] }

                Section(L10n.settingsSpritePacks) {
                    if visibleSpritePackItems.isEmpty {
                        Text(spritePackItems.isEmpty ? L10n.settingsNoSpritePacks : L10n.tr("settings.sprites.no_match"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(visibleSpritePackItems) { item in
                            spritePackRow(for: item)
                        }
                    }

                    HStack(spacing: 12) {
                        Button(L10n.settingsSpritePacksImport) {
                            Task {
                                if let error = await onImportPack() {
                                    errorMessage = error
                                    showError = true
                                }
                            }
                        }

                        Button(L10n.settingsSpritePacksCreateTemplate) {
                            Task {
                                if let error = await onCreateTemplate() {
                                    errorMessage = error
                                    showError = true
                                }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }

            if searchResults.visibleSections.contains(.chatAppearance) {
                Section(L10n.tr("settings.chat.section")) {
                    Toggle(isOn: $chatWindowTranslucencyEnabled) {
                        Label(L10n.tr("settings.chat.translucent"), systemImage: "rectangle.on.rectangle")
                    }
                    .onChange(of: chatWindowTranslucencyEnabled) { _, newValue in
                        // Fresh profiles sit at 100%, where translucency changes nothing visible.
                        if newValue, chatWindowOpacity >= ChatAppearanceSettings.maximumOpacity {
                            chatWindowOpacity = 0.85
                        }
                        saveChatAppearance(enabled: newValue, opacity: chatWindowOpacity)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(L10n.tr("settings.chat.opacity"), systemImage: "circle.lefthalf.filled")
                            Spacer()
                            Text("\(Int((chatWindowOpacity * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Slider(
                            value: $chatWindowOpacity,
                            in: ChatAppearanceSettings.minimumOpacity...ChatAppearanceSettings.maximumOpacity,
                            step: 0.05
                        )
                            .disabled(!chatWindowTranslucencyEnabled)
                            .onChange(of: chatWindowOpacity) { _, newValue in
                                let resolvedOpacity = Self.normalizedChatWindowOpacity(newValue)
                                if resolvedOpacity != newValue {
                                    chatWindowOpacity = resolvedOpacity
                                }
                                saveChatAppearance(
                                    enabled: chatWindowTranslucencyEnabled,
                                    opacity: resolvedOpacity
                                )
                            }
                    }
                    .opacity(chatWindowTranslucencyEnabled ? 1 : 0.55)
                }
            }

            if searchResults.visibleSections.contains(.desktopAwareness) {
                let visibleDesktopRuleIndices = searchResults.desktopRuleIndices

                Section(L10n.tr("settings.desktop.section")) {
                Toggle(L10n.tr("settings.desktop.enable"), isOn: $desktopAwarenessEnabled)
                    .onChange(of: desktopAwarenessEnabled) { _, newValue in
                        onSetDesktopAwarenessEnabled(newValue)
                    }

                Text(L10n.tr("settings.desktop.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if visibleDesktopRuleIndices.isEmpty {
                    Text(L10n.tr("settings.desktop.no_rules"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(visibleDesktopRuleIndices, id: \.self) { index in
                        let ruleID = desktopAwarenessRules[index].id
                        DesktopAwarenessRuleEditor(
                            rule: $desktopAwarenessRules[index],
                            isExpanded: Binding(
                                get: { expandedDesktopRuleIDs.contains(ruleID) },
                                set: { isExpanded in
                                    if isExpanded {
                                        expandedDesktopRuleIDs.insert(ruleID)
                                    } else {
                                        expandedDesktopRuleIDs.remove(ruleID)
                                    }
                                }
                            ),
                            availableAnimations: Self.availableDesktopAnimations,
                            onDelete: {
                                removeDesktopAwarenessRule(id: ruleID)
                            }
                        )
                    }
                }

                HStack {
                    Button {
                        addDesktopAwarenessRule()
                    } label: {
                        Label(L10n.tr("settings.desktop.add_rule"), systemImage: "plus")
                    }

                    Spacer()

                    if let desktopAwarenessStatusMessage {
                        Text(desktopAwarenessStatusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button(L10n.tr("settings.common.save")) {
                        saveDesktopAwarenessRules()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 4)
            }
            }

            if searchResults.visibleSections.contains(.weatherAwareness) {
                Section(L10n.tr("settings.weather.section")) {
                Toggle(L10n.tr("settings.weather.enable"), isOn: $weatherAwarenessEnabled)
                    .onChange(of: weatherAwarenessEnabled) { _, newValue in
                        onSetWeatherAwarenessEnabled(newValue)
                    }

                Text(L10n.tr("settings.weather.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let currentWeatherSummary, !currentWeatherSummary.isEmpty {
                    HStack {
                        Text(L10n.tr("settings.weather.current"))
                            .font(.subheadline)
                        Text(currentWeatherSummary)
                            .font(.subheadline.weight(.medium))
                    }
                } else {
                    Text(weatherAwarenessEnabled ? L10n.tr("settings.weather.waiting") : L10n.tr("settings.weather.off"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if weatherAwarenessEnabled {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.tr("settings.weather.coords_hint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Text(L10n.tr("settings.weather.latitude"))
                                .font(.caption)
                                .frame(width: 30)
                            TextField(L10n.tr("settings.weather.lat_placeholder"), text: $weatherLatitude)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 100)
                            Text(L10n.tr("settings.weather.longitude"))
                                .font(.caption)
                                .frame(width: 30)
                            TextField(L10n.tr("settings.weather.lon_placeholder"), text: $weatherLongitude)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 100)
                            Button(L10n.tr("settings.common.save")) {
                                let lat = Double(weatherLatitude)
                                let lon = Double(weatherLongitude)
                                onSaveWeatherLocation(lat, lon)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }

                    HStack {
                        Text(L10n.tr("settings.weather.interval"))
                            .font(.caption)
                        Picker("", selection: $weatherRefreshMinutes) {
                            Text(L10n.tr("settings.weather.minutes_30")).tag(30)
                            Text(L10n.tr("settings.weather.hour_1")).tag(60)
                            Text(L10n.tr("settings.weather.hour_2")).tag(120)
                            Text(L10n.tr("settings.weather.hour_4")).tag(240)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 300)
                        .onChange(of: weatherRefreshMinutes) { _, newValue in
                            onSaveWeatherLocation(Double(weatherLatitude), Double(weatherLongitude))
                            onSetWeatherRefreshInterval(Double(newValue) * 60)
                        }
                    }
                }
            }
            }

            if searchResults.visibleSections.contains(.sound) {
                Section(L10n.tr("settings.sound.section")) {
                Toggle(L10n.tr("settings.sound.enable"), isOn: $soundEnabled)
                    .onChange(of: soundEnabled) { _, newValue in
                        onSetSoundEnabled(newValue)
                    }

                Text(L10n.tr("settings.sound.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if soundEnabled {
                    HStack {
                        Text(L10n.tr("settings.sound.volume"))
                        Slider(value: $soundVolume, in: 0...1)
                            .onChange(of: soundVolume) { _, newValue in
                                onSetSoundVolume(Float(newValue))
                            }
                    }
                }
            }
            }

            // ─── AI & 通信 ───
            if searchResults.visibleSections.contains(.aiConfiguration) {
                Section {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(statusColor(for: liveAIStatus))
                            .frame(width: 10, height: 10)
                        Text(aiStatusText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("settings.ai.json_edit")) {
                            openAIAdvancedEditor()
                        }
                        .buttonStyle(.bordered)
                        Button(L10n.settingsAITestConnection) {
                            guard scheduleAIConfigSave(immediate: true) else { return }
                            liveAIStatus = .connecting
                            onTestConnection()

                            Task { @MainActor in
                                for _ in 0..<60 {
                                    try? await Task.sleep(for: .seconds(1))
                                    let status = aiStatusProvider()
                                    liveAIStatus = status
                                    if case .connecting = status {
                                        continue
                                    }
                                    break
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                    }

                    if let aiConfigSaveError {
                        Text(String(format: L10n.tr("settings.ai.save_failed"), aiConfigSaveError ?? ""))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Picker(L10n.settingsAIBackend, selection: $aiBackend) {
                        ForEach(AIEngine.AIBackend.allCases, id: \.self) { backend in
                            Text(aiBackendTitle(backend)).tag(backend)
                        }
                    }
                    .onChange(of: aiBackend) { _, newValue in
                        ollamaModel = AIModelSelection.resolvedModel(ollamaModel, for: newValue)
                        scheduleAIConfigSave(immediate: true)
                    }

                    LabeledContent(L10n.settingsAIEndpoint) {
                        TextField(aiEndpointPlaceholder, text: $ollamaEndpoint)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: ollamaEndpoint) { _, _ in
                                scheduleAIConfigSave()
                            }
                    }

                    LabeledContent(L10n.settingsAIModel) {
                        TextField(aiBackend.defaultModel, text: $ollamaModel)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: ollamaModel) { _, _ in
                                scheduleAIConfigSave()
                            }
                    }

                    if aiBackend == .openAICompatible {
                        LabeledContent(L10n.tr("settings.ai.api_key")) {
                            SecureField("sk-…", text: $openAIApiKey)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: openAIApiKey) { _, _ in
                                    scheduleAIConfigSave()
                                }
                        }
                    }

                } header: {
                    Text(L10n.settingsAI)
                } footer: {
                    Text(L10n.tr("settings.ai.backend_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if searchResults.visibleSections.contains(.remoteMemory) {
                Section {
                    Toggle(L10n.tr("settings.memory.enable"), isOn: $memoryWorkerEnabled)
                        .onChange(of: memoryWorkerEnabled) { _, _ in
                            saveAIMemoryConfig(immediate: true)
                        }

                    Group {
                        LabeledContent(L10n.tr("settings.memory.endpoint")) {
                            TextField("https://memory.example.com", text: $memoryWorkerEndpoint)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: memoryWorkerEndpoint) { _, _ in
                                    saveAIMemoryConfig()
                                }
                        }

                        LabeledContent(L10n.tr("settings.memory.auth")) {
                            Picker("", selection: $memoryWorkerAuthMode) {
                                Text("Bearer").tag("bearer")
                                Text(L10n.tr("settings.memory.auth_signed")).tag("signed")
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 200)
                            .onChange(of: memoryWorkerAuthMode) { _, _ in
                                saveAIMemoryConfig(immediate: true)
                            }
                        }

                        if memoryWorkerAuthMode == "bearer" {
                            LabeledContent(L10n.tr("settings.memory.auth_bearer")) {
                                SecureField("Token", text: $memoryWorkerSecret)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: memoryWorkerSecret) { _, _ in
                                        saveAIMemoryConfig()
                                    }
                            }
                        } else if memoryWorkerAuthMode == "signed" {
                            LabeledContent(L10n.tr("settings.memory.secret")) {
                                SecureField("API_SECRET", text: $memoryWorkerSecret)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: memoryWorkerSecret) { _, _ in
                                        saveAIMemoryConfig()
                                    }
                            }
                        }

                        LabeledContent(L10n.tr("settings.memory.scope")) {
                            TextField("general", text: $memoryWorkerScope)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: memoryWorkerScope) { _, _ in
                                    saveAIMemoryConfig()
                                }
                        }

                        LabeledContent(L10n.tr("settings.memory.limit")) {
                            HStack(spacing: 8) {
                                TextField("5", value: $memoryWorkerQueryLimit, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 64)
                                    .onChange(of: memoryWorkerQueryLimit) { _, _ in
                                        saveAIMemoryConfig()
                                    }
                                Text(L10n.tr("settings.memory.limit_suffix"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Button(L10n.tr("settings.memory.test_read")) {
                                    Task { @MainActor in
                                        memoryWorkerConnectionMessage = L10n.tr("settings.memory.reading")
                                        memoryWorkerConnectionFailed = false

                                        if let error = await onTestAIMemoryConnection(),
                                           !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            memoryWorkerConnectionMessage = String(format: L10n.tr("settings.memory.failed"), error)
                                            memoryWorkerConnectionFailed = true
                                        } else {
                                            memoryWorkerConnectionMessage = L10n.tr("settings.memory.ok")
                                            memoryWorkerConnectionFailed = false
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)

                                Button(L10n.tr("settings.memory.test_write")) {
                                    Task { @MainActor in
                                        memoryWorkerWriteMessage = L10n.tr("settings.memory.writing")
                                        memoryWorkerWriteFailed = false

                                        if let error = await onTestAIMemoryWrite(),
                                           !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            memoryWorkerWriteMessage = String(format: L10n.tr("settings.memory.failed"), error)
                                            memoryWorkerWriteFailed = true
                                        } else {
                                            memoryWorkerWriteMessage = L10n.tr("settings.memory.ok")
                                            memoryWorkerWriteFailed = false
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)

                                Spacer()
                            }

                            if let memoryWorkerConnectionMessage {
                                Text(String(format: L10n.tr("settings.memory.read_prefix"), memoryWorkerConnectionMessage))
                                    .font(.caption)
                                    .foregroundStyle(memoryWorkerConnectionFailed ? .red : .green)
                                    .lineLimit(2)
                            }

                            if let memoryWorkerWriteMessage {
                                Text(String(format: L10n.tr("settings.memory.write_prefix"), memoryWorkerWriteMessage))
                                    .font(.caption)
                                    .foregroundStyle(memoryWorkerWriteFailed ? .red : .green)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .disabled(!memoryWorkerEnabled)
                    .opacity(memoryWorkerEnabled ? 1 : 0.45)
                } header: {
                    Text(L10n.tr("settings.memory.section"))
                } footer: {
                    Text(L10n.tr("settings.memory.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if searchResults.visibleSections.contains(.notifications) {
                Section(L10n.settingsNotifications) {
                Text(L10n.settingsNotificationsGithub)
                    .font(.headline)

                Text(L10n.settingsNotificationsGithubToken)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                SecureField(L10n.settingsNotificationsGithubTokenPlaceholder, text: $githubToken)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: githubToken) { _, _ in
                        scheduleNotificationConfigSave()
                    }

                Text(L10n.settingsNotificationsWebhook)
                    .font(.headline)

                Toggle(L10n.settingsNotificationsWebhookEnabled, isOn: $webhookEnabled)
                    .onChange(of: webhookEnabled) { _, _ in
                        scheduleNotificationConfigSave(immediate: true)
                    }

                if webhookEnabled {
                    HStack {
                        Text(L10n.settingsNotificationsWebhookPort)

                        TextField("19280", value: $webhookPort, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                            .onChange(of: webhookPort) { _, _ in
                                scheduleNotificationConfigSave()
                            }
                    }

                    SecureField(L10n.tr("settings.notifications.webhook_secret"), text: $webhookSecret)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: webhookSecret) { _, _ in
                            scheduleNotificationConfigSave()
                        }

                    Text(String(format: L10n.settingsNotificationsWebhookHint, webhookPort))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            }

            // ─── 扩展 ───
            if searchResults.visibleSections.contains(.plugins) {
                let visiblePlugins = searchResults.pluginIndices.map { pluginSettingsViewModel.plugins[$0] }

                Section(L10n.settingsPlugins) {
                HStack {
                    Text(L10n.tr("settings.plugins.template_hint"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button(L10n.tr("settings.plugins.create")) {
                        if newPluginName.isEmpty {
                            newPluginName = "My Plugin"
                        }
                        showPluginCreator = true
                    }
                }
                .padding(.vertical, 4)

                if !searchKeyword.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        Text(String(format: L10n.tr("settings.plugins.filter"), searchKeyword))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if visiblePlugins.isEmpty {
                    Text(pluginSettingsViewModel.plugins.isEmpty ? L10n.settingsNoPlugins : L10n.tr("settings.plugins.no_match"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(visiblePlugins) { plugin in
                        let isEditingPlugin = editingPluginID == plugin.id

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top, spacing: 14) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(plugin.name)
                                            .font(.headline)

                                        Text(plugin.version)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)

                                        if plugin.isBuiltIn {
                                            Text(L10n.tr("settings.plugins.builtin"))
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.secondary.opacity(0.2))
                                                .clipShape(Capsule())
                                        }
                                    }

                                    Text(plugin.description)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer(minLength: 12)

                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { plugin.isEnabled },
                                        set: { pluginSettingsViewModel.togglePlugin(plugin.id, enabled: $0) }
                                    )
                                )
                                .labelsHidden()
                            }
                            .contextMenu {
                                Button(L10n.tr("settings.plugins.reveal")) {
                                    onRevealPluginInFinder(plugin.id)
                                }

                                if plugin.isDeclarative, plugin.directory != nil {
                                    Button(isEditingPlugin ? L10n.tr("settings.plugins.rules_collapse") : L10n.tr("settings.plugins.rules_edit")) {
                                        togglePluginEditor(for: plugin.id)
                                    }
                                }

                                if !plugin.isBuiltIn {
                                    Divider()

                                    Button(L10n.tr("settings.plugins.uninstall"), role: .destructive) {
                                        pendingPluginDeleteID = plugin.id
                                        showPluginDeleteConfirm = true
                                    }
                                }
                            }

                            if isEditingPlugin, let directory = plugin.directory {
                                PluginTriggerEditor(
                                    directory: directory,
                                    onReloadPlugins: onReloadPlugins
                                ) { message in
                                    errorMessage = message
                                    showError = true
                                } onSaved: {
                                    Task {
                                        await pluginSettingsViewModel.refresh()
                                    }
                                }
                                .padding(.leading, 12)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            }

            if searchResults.visibleSections.contains(.capabilities) {
                let visibleCapabilityIndices = searchResults.capabilityIndices

                Section(L10n.settingsCapabilities) {
                    if visibleCapabilityIndices.isEmpty {
                        Text(searchKeyword.isEmpty ? L10n.tr("settings.capability.empty") : L10n.tr("settings.capability.no_match"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }

                    ForEach(visibleCapabilityIndices, id: \.self) { index in
                        let item = capabilityItems[index]
                    HStack(alignment: .center, spacing: 14) {
                        Circle()
                            .fill(statusColor(for: item.status))
                            .frame(width: 10, height: 10)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(.headline)

                            Text(item.description)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }
                    .padding(.vertical, 6)
                    }

                    if visibleCapabilityIndices.isEmpty || searchKeyword.isEmpty {
                        shortcutPermissionRow
                    }
                }
            }
        }
        .listStyle(.inset)
        .searchable(text: $settingsSearchText, placement: .toolbar, prompt: L10n.tr("settings.search.prompt"))
        .navigationTitle(L10n.settingsTitle)
        .frame(minWidth: 420, minHeight: 360)
        .alert(L10n.settingsSpritePacksImportError, isPresented: $showError) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .alert(L10n.settingsSpritePacksDeleteConfirm, isPresented: $showDeleteConfirm) {
            Button(L10n.settingsSpritePacksDelete, role: .destructive) {
                guard let id = pendingDeleteID else {
                    return
                }

                Task {
                    if let error = await onDeletePack(id) {
                        errorMessage = error
                        showError = true
                    }
                    pendingDeleteID = nil
                }
            }

            Button(L10n.settingsPetManagementCancel, role: .cancel) {
                pendingDeleteID = nil
            }
        }
        .alert(L10n.tr("settings.plugins.uninstall_confirm"), isPresented: $showPluginDeleteConfirm) {
            Button(L10n.tr("settings.plugins.uninstall"), role: .destructive) {
                guard let id = pendingPluginDeleteID else {
                    return
                }

                Task {
                    if let error = await onDeletePlugin(id) {
                        errorMessage = error
                        showError = true
                    } else {
                        if editingPluginID == id {
                            editingPluginID = nil
                        }
                        await pluginSettingsViewModel.refresh()
                    }
                    pendingPluginDeleteID = nil
                }
            }

            Button(L10n.tr("settings.common.cancel"), role: .cancel) {
                pendingPluginDeleteID = nil
            }
        } message: {
            Text(L10n.tr("settings.plugins.uninstall_detail"))
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityGranted = AXIsProcessTrusted()
        }
        .onAppear {
            liveAIStatus = aiStatusProvider()
            accessibilityGranted = AXIsProcessTrusted()
            // Pet size can change from the status-bar menu while this surface stays cached.
            petProfiles = loadPetProfiles()
        }
        .task {
            await pluginSettingsViewModel.refresh()
        }
        .onDisappear {
            if aiConfigIsDirty {
                scheduleAIConfigSave(immediate: true)
            } else {
                pendingAIConfigSaveTask?.cancel()
                pendingAIConfigSaveTask = nil
            }
            // A pending debounce is an edit that has not been saved yet: write it, do not drop it.
            if pendingAIMemorySaveTask != nil { saveAIMemoryConfig(immediate: true) }
            if pendingNotificationSaveTask != nil { scheduleNotificationConfigSave(immediate: true) }
            if let petID = pendingPetSoundPetID { schedulePetSoundSave(for: petID, immediate: true) }
        }
        .sheet(isPresented: $showPluginCreator) {
            pluginCreatorSheet
        }
        .sheet(isPresented: $showAIAdvancedEditor) {
            AIAdvancedConfigEditor(
                initialJSON: aiAdvancedConfigJSON,
                onApply: applyAIAdvancedDraft,
                onCancel: { showAIAdvancedEditor = false }
            )
        }
    }

    private var pluginCreatorSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.tr("settings.plugins.create_title"))
                .font(.title3.weight(.semibold))

            TextField(L10n.tr("settings.plugins.name"), text: $newPluginName)
                .textFieldStyle(.roundedBorder)

            TextField(L10n.tr("settings.plugins.description"), text: $newPluginDescription)
                .textFieldStyle(.roundedBorder)

            Picker(L10n.tr("settings.plugins.template_type"), selection: $selectedPluginTemplate) {
                ForEach(PluginTemplateOption.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)

            HStack {
                Spacer()

                Button(L10n.tr("settings.common.cancel")) {
                    showPluginCreator = false
                }

                Button(L10n.tr("settings.plugins.create_action")) {
                    let name = newPluginName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let description = newPluginDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else {
                        errorMessage = L10n.tr("settings.plugins.name_required")
                        showError = true
                        return
                    }

                    Task {
                        if let error = await onCreatePlugin(name, description, selectedPluginTemplate.rawValue) {
                            errorMessage = error
                            showError = true
                        } else {
                            showPluginCreator = false
                            await pluginSettingsViewModel.refresh()
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 460)
    }

    private var searchKeyword: String {
        settingsSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var settingsSearchResults: SettingsSearchResults {
        let query = settingsSearchText
        let petIndices = SettingsSearchMatcher.matchingIndices(
            in: petProfiles,
            query: query,
            parent: .petManagement,
            searchableFields: { pet in
                [
                    pet.name,
                    pet.spritePack,
                    appearanceName(for: pet),
                    pet.gender,
                    pet.age,
                    pet.personality,
                    pet.hobbies,
                ]
            },
            preserve: { $0.id == editingPetID }
        )
        let spritePackIndices = SettingsSearchMatcher.matchingIndices(
            in: spritePackItems,
            query: query,
            parent: .spritePacks,
            searchableFields: { item in
                [item.name, item.id, item.directory.lastPathComponent]
            }
        )
        let desktopRuleIndices = SettingsSearchMatcher.matchingIndices(
            in: desktopAwarenessRules,
            query: query,
            parent: .desktopAwareness,
            searchableFields: { rule in
                [rule.category, rule.animation]
                    + rule.bundleIdPatterns
                    + rule.bubbleTexts
            }
        )
        let plugins = pluginSettingsViewModel.plugins
        let pluginIndices = SettingsSearchMatcher.matchingIndices(
            in: plugins,
            query: query,
            parent: .plugins,
            searchableFields: { plugin in
                [plugin.name, plugin.id, plugin.version, plugin.description]
            }
        )
        let capabilityIndices = SettingsSearchMatcher.matchingIndices(
            in: capabilityItems,
            query: query,
            parent: .capabilities,
            searchableFields: { item in
                [item.name, item.id, item.description]
            }
        )

        var dynamicMatches: Set<SettingsSectionID> = []
        if !petIndices.isEmpty {
            dynamicMatches.insert(.petManagement)
        }
        if !spritePackIndices.isEmpty {
            dynamicMatches.insert(.spritePacks)
        }
        if !desktopRuleIndices.isEmpty {
            dynamicMatches.insert(.desktopAwareness)
        }
        if !pluginIndices.isEmpty {
            dynamicMatches.insert(.plugins)
        }
        if !capabilityIndices.isEmpty {
            dynamicMatches.insert(.capabilities)
        }

        return SettingsSearchResults(
            visibleSections: SettingsSearchMatcher.visibleSections(
                selectedScope: settingsScope,
                query: query,
                dynamicMatches: dynamicMatches
            ),
            petIndices: petIndices,
            spritePackIndices: spritePackIndices,
            desktopRuleIndices: desktopRuleIndices,
            pluginIndices: pluginIndices,
            capabilityIndices: capabilityIndices
        )
    }

    private func saveChatAppearance(enabled: Bool, opacity: Double) {
        onSaveChatAppearance(enabled, Self.normalizedChatWindowOpacity(opacity))
    }

    private static func normalizedChatWindowOpacity(_ value: Double) -> Double {
        ChatAppearanceSettings.normalizedOpacity(value)
    }

    /// Global shortcuts (pause companion, quick chat) and the input guard all need Accessibility;
    /// without this row the app is silently missing them and never says so.
    @ViewBuilder
    private var shortcutPermissionRow: some View {
        if !accessibilityGranted {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 14) {
                    Circle()
                        .fill(Color.yellow)
                        .frame(width: 10, height: 10)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.tr("settings.permissions.title"))
                            .font(.headline)
                        Text(L10n.tr("settings.permissions.detail"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button(L10n.tr("settings.permissions.open")) {
                        onRequestAccessibility()
                        accessibilityGranted = AXIsProcessTrusted()
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func statusColor(for status: CapabilityItemStatus) -> Color {
        switch status {
        case .active:
            return .green
        case .needsPermission:
            return .yellow
        case .inactive:
            return .gray
        }
    }

    private var aiEndpointPlaceholder: String {
        switch aiBackend {
        case .ollama:
            return "http://localhost:11434"
        case .openAICompatible:
            return "https://api.openai.com/v1"
        }
    }

    private var aiStatusText: String {
        switch liveAIStatus {
        case .ready:
            return L10n.settingsAIStatusReady
        case .notConfigured:
            return L10n.settingsAIStatusNotConfigured
        case .connecting:
            return L10n.settingsAIStatusConnecting
        case .error(let message):
            if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return L10n.settingsAIStatusError
            }
            return "\(L10n.settingsAIStatusError): \(message)"
        }
    }

    private func aiBackendTitle(_ backend: AIEngine.AIBackend) -> String {
        switch backend {
        case .ollama:
            return L10n.settingsAIBackendOllama
        case .openAICompatible:
            return L10n.tr("settings.ai.backend_openai")
        }
    }

    private func statusColor(for status: AIEngineStatus) -> Color {
        switch status {
        case .ready:
            return .green
        case .connecting:
            return .orange
        case .notConfigured:
            return .red
        case .error:
            return .red
        }
    }

    @discardableResult
    private func scheduleAIConfigSave(immediate: Bool = false) -> Bool {
        pendingAIConfigSaveTask?.cancel()
        pendingAIConfigSaveTask = nil
        aiConfigIsDirty = true
        let endpoint = ollamaEndpoint
        let model = ollamaModel
        let prompt = aiSystemPrompt
        let backend = aiBackend
        let apiKey = openAIApiKey
        let mcpJSON = mcpServersJSON

        let performSave = { [onSaveAIConfig] in
            let error = onSaveAIConfig(endpoint, model, prompt, backend, apiKey, mcpJSON)
            pendingAIConfigSaveTask = nil
            if let error {
                aiConfigSaveError = error
                return false
            }
            aiConfigSaveError = nil
            aiConfigIsDirty = false
            return true
        }

        guard !immediate else {
            return performSave()
        }

        pendingAIConfigSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            _ = performSave()
        }
        return true
    }

    private var aiAdvancedConfigJSON: String {
        AIAdvancedConfigJSON.encode(
            .init(
                backend: aiBackend.rawValue,
                endpoint: ollamaEndpoint,
                model: ollamaModel,
                apiKey: openAIApiKey,
                systemPrompt: aiSystemPrompt,
                mcpServersJSON: mcpServersJSON
            )
        )
    }

    private func openAIAdvancedEditor() {
        showAIAdvancedEditor = true
    }

    /// Applies the JSON patch to the form state and routes through the normal
    /// save paths; returns a localized error for the sheet to display.
    private func applyAIAdvancedDraft(_ draft: String) -> String? {
        let parsed = AIAdvancedConfigJSON.parse(draft)
        if let message = parsed.error {
            return message
        }
        guard let patch = parsed.patch else { return nil }
        // Validate before assigning: a rejected patch must leave the form exactly as it was.
        var normalizedServers: String?
        if let servers = patch.mcpServersJSON {
            let normalized = servers.trimmingCharacters(in: .whitespacesAndNewlines)
            if let validationError = MCPSettingsSummary.validationError(for: normalized) {
                return "MCP: \(validationError)"
            }
            normalizedServers = normalized
        }
        if let backendText = patch.backend, let mapped = AIEngine.AIBackend(rawValue: backendText) {
            aiBackend = mapped
            ollamaModel = AIModelSelection.resolvedModel(ollamaModel, for: mapped)
        }
        if let endpoint = patch.endpoint { ollamaEndpoint = endpoint }
        if let model = patch.model { ollamaModel = model }
        if let apiKey = patch.apiKey { openAIApiKey = apiKey }
        if let systemPrompt = patch.systemPrompt { aiSystemPrompt = systemPrompt }
        if let servers = normalizedServers { mcpServersJSON = servers }
        if patch.touchedAIKeys {
            scheduleAIConfigSave(immediate: true)
        }
        showAIAdvancedEditor = false
        return nil
    }

    private func scheduleNotificationConfigSave(immediate: Bool = false) {
        pendingNotificationSaveTask?.cancel()
        let token = githubToken
        let enabled = webhookEnabled
        let port = webhookPort
        let secret = webhookSecret

        let performSave = { [onSaveNotificationConfig] in
            onSaveNotificationConfig(token, enabled, port, secret)
        }

        guard !immediate else {
            performSave()
            return
        }

        pendingNotificationSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            performSave()
        }
    }

    private func schedulePetSoundSave(for petID: UUID, immediate: Bool = false) {
        pendingPetSoundSaveTask?.cancel()
        pendingPetSoundPetID = petID
        let usesCustomSound = editUsesCustomSound
        let enabled = editSoundEnabled
        let volume = Float(editSoundVolume)

        let performSave = { [onUpdatePetSound] in
            onUpdatePetSound(
                petID,
                usesCustomSound ? enabled : nil,
                usesCustomSound ? volume : nil
            )
        }

        guard !immediate else {
            performSave()
            pendingPetSoundPetID = nil
            return
        }

        pendingPetSoundSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            performSave()
            pendingPetSoundPetID = nil
        }
    }

    private func saveAIMemoryConfig(immediate: Bool = false) {
        pendingAIMemorySaveTask?.cancel()
        let trimmedEndpoint = memoryWorkerEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAuthMode = memoryWorkerAuthMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let resolvedAuthMode = ["bearer", "signed"].contains(trimmedAuthMode) ? trimmedAuthMode : "signed"
        let trimmedSecret = memoryWorkerSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedScope = memoryWorkerScope.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedLimit = max(1, min(100, memoryWorkerQueryLimit))

        if clampedLimit != memoryWorkerQueryLimit {
            memoryWorkerQueryLimit = clampedLimit
        }

        let performSave = { [onSaveAIMemoryConfig] in
            onSaveAIMemoryConfig(
                memoryWorkerEnabled,
                trimmedEndpoint,
                resolvedAuthMode,
                trimmedSecret,
                trimmedScope,
                clampedLimit
            )
        }

        guard !immediate else {
            performSave()
            return
        }

        pendingAIMemorySaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            performSave()
        }
    }

    /// 宠物编辑表单里标签列的统一宽度，让「名字 / 外观 / 体型 …」一列对齐。
    private static let petFormLabelWidth: CGFloat = 60

    /// 表单行：左侧统一宽度的次要色标签 + 右侧控件，取代散落的 `Text(...).frame(width: 50)`。
    @ViewBuilder
    private func formRow<Content: View>(
        _ label: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: Self.petFormLabelWidth, alignment: .leading)
            content()
        }
    }

    @ViewBuilder
    private func collapsibleSection<Content: View>(
        _ title: String,
        icon: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.accentColor.opacity(0.12))
                        )
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 0 : -90))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                VStack(alignment: .leading, spacing: 8) {
                    content()
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func spritePackRow(for item: SpritePackDisplayItem) -> some View {
        let packDirectory: URL? = item.directory

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                SpritePackPreviewView(packDirectory: packDirectory, previewSize: 48)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(item.name)
                            .font(.headline)

                        if item.isBuiltIn {
                            Text(L10n.settingsSpritePacksBuiltIn)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.2))
                                .clipShape(Capsule())
                        }
                    }

                    Text(spritePackMetadataText(for: item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(L10n.settingsSpritePacksRevealFinder) {
                    onRevealInFinder(item.id)
                }
                .buttonStyle(.borderless)

                if !item.isBuiltIn {
                    Button(L10n.settingsSpritePacksExport) {
                        Task {
                            if let error = await onExportPack(item.id) {
                                errorMessage = error
                                showError = true
                            }
                        }
                    }
                    .buttonStyle(.borderless)

                    Button(L10n.settingsSpritePacksDelete, role: .destructive) {
                        pendingDeleteID = item.id
                        showDeleteConfirm = true
                    }
                    .buttonStyle(.borderless)
                }

            }
            .contextMenu {
                Button(L10n.settingsSpritePacksRevealFinder) {
                    onRevealInFinder(item.id)
                }

                if !item.isBuiltIn {
                    Button(L10n.settingsSpritePacksExport) {
                        Task {
                            if let error = await onExportPack(item.id) {
                                errorMessage = error
                                showError = true
                            }
                        }
                    }

                    Divider()

                    Button(L10n.settingsSpritePacksDelete, role: .destructive) {
                        pendingDeleteID = item.id
                        showDeleteConfirm = true
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func togglePluginEditor(for pluginID: String) {
        editingPluginID = editingPluginID == pluginID ? nil : pluginID
    }

    private func spritePackMetadataText(for item: SpritePackDisplayItem) -> String {
        let states = String(format: L10n.settingsSpritePacksStatesCount, item.stateCount)
        let frames = String(format: L10n.settingsSpritePacksFramesCount, item.totalFrameCount)
        return "\(states) · \(frames)"
    }

    private func normalizedPetName(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func spritePackName(for id: String) -> String {
        spritePackItems.first(where: { $0.id == id })?.name ?? id
    }

    private func appearanceName(for pet: PetProfileItem) -> String {
        spritePackName(for: pet.spritePack)
    }

    private func spritePackDirectory(for id: String) -> URL? {
        spritePackItems.first(where: { $0.id == id })?.directory
    }

    private func editingPetLanguageTarget(for pet: PetProfileItem) -> PetProfileItem {
        PetProfileItem(
            id: pet.id,
            name: normalizedPetName(editName, fallback: pet.name),
            spritePack: editAppearance.packID,
            size: editSize,
            gender: editGender,
            age: editAge,
            personality: editPersonality,
            hobbies: editHobbies,
            customLanguage: pet.customLanguage,
            soundEnabled: pet.soundEnabled,
            soundVolume: pet.soundVolume,
            keyboardLayout: pet.keyboardLayout,
            keyboardFacing: pet.keyboardFacing,
            headset: pet.headset,
            collar: pet.collar
        )
    }

    private func startEditing(_ pet: PetProfileItem) {
        pendingPetSoundSaveTask?.cancel()
        editName = pet.name
        editAppearance = PetAppearanceChoice(packID: pet.spritePack, skin: nil)
        editSize = pet.size
        editKeyboardLayout = pet.keyboardLayout ?? (pet.spritePack == "KimiCat" ? "compact" : "full")
        editKeyboardFacing = pet.keyboardFacing ?? "cat"
        editHeadset = pet.headset ?? (pet.spritePack == "KimiCat")
        editCollar = pet.collar ?? "none"
        editGender = pet.gender
        editAge = pet.age
        editPersonality = pet.personality
        editHobbies = pet.hobbies
        editUsesCustomSound = pet.soundEnabled != nil || pet.soundVolume != nil
        editSoundEnabled = pet.soundEnabled ?? soundEnabled
        editSoundVolume = Double(pet.soundVolume ?? Float(soundVolume))
        editBasicExpanded = true
        editLanguageExpanded = false
        editSoundExpanded = false
        editResetExpanded = false
        editingPetID = pet.id
    }

    private func refreshPetProfiles(reloadEditingPetID: UUID? = nil) {
        let latestProfiles = loadPetProfiles()
        petProfiles = latestProfiles

        guard let targetID = reloadEditingPetID,
              let pet = latestProfiles.first(where: { $0.id == targetID })
        else {
            return
        }

        startEditing(pet)
    }

    private func addDesktopAwarenessRule() {
        let newRule = EditableDesktopAwarenessRule(
            category: "new-rule",
            bundleIdPatterns: [""],
            animation: Self.availableDesktopAnimations.first ?? "idle",
            bubbleTexts: [""],
            bubbleInterval: 30
        )
        desktopAwarenessRules.append(newRule)
        expandedDesktopRuleIDs.insert(newRule.id)
        desktopAwarenessStatusMessage = nil
    }

    private func removeDesktopAwarenessRule(id: UUID) {
        desktopAwarenessRules.removeAll { $0.id == id }
        expandedDesktopRuleIDs.remove(id)
        desktopAwarenessStatusMessage = nil
    }

    private func saveDesktopAwarenessRules() {
        let rulesToSave = desktopAwarenessRules.map(\.appBehaviorRule)
        if let error = onSaveDesktopAwarenessRules(rulesToSave) {
            desktopAwarenessStatusMessage = error
        } else {
            desktopAwarenessStatusMessage = L10n.tr("settings.saved")
        }
    }

    private static let defaultCapabilityItems: [CapabilityItem] = [
        CapabilityItem(
            id: "screen-awareness",
            name: L10n.capabilityScreenAwarenessName,
            description: L10n.capabilityScreenAwarenessDescription,
            status: .needsPermission,
            isEnabled: false
        ),
        CapabilityItem(
            id: "calendar-access",
            name: L10n.capabilityCalendarAccessName,
            description: L10n.capabilityCalendarAccessDescription,
            status: .inactive,
            isEnabled: false
        ),
        CapabilityItem(
            id: "focus-monitoring",
            name: L10n.capabilityFocusMonitoringName,
            description: L10n.capabilityFocusMonitoringDescription,
            status: .active,
            isEnabled: true
        )
    ]

    private static let availableDesktopAnimations = AnimationState.allCases
        .filter { $0 != .drag }
        .map(\.rawValue)
}

private struct EditableDesktopAwarenessRule: Identifiable {
    let id: UUID
    var category: String
    var bundleIdPatterns: [String]
    var animation: String
    var bubbleTexts: [String]
    var bubbleInterval: Double

    init(
        id: UUID = UUID(),
        category: String,
        bundleIdPatterns: [String],
        animation: String,
        bubbleTexts: [String],
        bubbleInterval: Double
    ) {
        self.id = id
        self.category = category
        self.bundleIdPatterns = bundleIdPatterns.isEmpty ? [""] : bundleIdPatterns
        self.animation = animation
        self.bubbleTexts = bubbleTexts.isEmpty ? [""] : bubbleTexts
        self.bubbleInterval = bubbleInterval
    }

    init(rule: AppBehaviorRule) {
        self.init(
            category: rule.category,
            bundleIdPatterns: rule.bundleIdPatterns,
            animation: rule.animation,
            bubbleTexts: rule.bubbleTexts,
            bubbleInterval: rule.bubbleInterval
        )
    }

    var appBehaviorRule: AppBehaviorRule {
        AppBehaviorRule(
            category: category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "untitled" : category.trimmingCharacters(in: .whitespacesAndNewlines),
            bundleIdPatterns: bundleIdPatterns.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            animation: animation.trimmingCharacters(in: .whitespacesAndNewlines),
            bubbleTexts: bubbleTexts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            bubbleInterval: bubbleInterval
        )
    }
}

private struct DesktopAwarenessRuleEditor: View {
    @Binding var rule: EditableDesktopAwarenessRule
    @Binding var isExpanded: Bool
    let availableAnimations: [String]
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayTitle)
                        .font(.headline)
                    Text(String(format: L10n.tr("settings.desktop.rule_summary"), rule.bundleIdPatterns.filter { !$0.isEmpty }.count, rule.bubbleTexts.filter { !$0.isEmpty }.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)

                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    .animation(.easeInOut(duration: 0.18), value: isExpanded)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L10n.tr("settings.desktop.category"))
                            .frame(width: 72, alignment: .leading)
                        TextField(L10n.tr("settings.desktop.category_hint"), text: $rule.category)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(alignment: .top) {
                        Text(L10n.tr("settings.desktop.animation"))
                            .frame(width: 72, alignment: .leading)
                        VStack(alignment: .leading, spacing: 6) {
                            Picker(L10n.tr("settings.desktop.animation"), selection: animationBinding) {
                                ForEach(availableAnimations, id: \.self) { animation in
                                    Text(animation).tag(animation)
                                }
                            }
                            .labelsHidden()

                            TextField(L10n.tr("settings.desktop.animation_custom"), text: animationBinding)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    HStack {
                        Text(L10n.tr("settings.desktop.interval"))
                            .frame(width: 72, alignment: .leading)
                        TextField("30", value: $rule.bubbleInterval, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                        Text(L10n.tr("settings.desktop.seconds"))
                            .foregroundStyle(.secondary)
                    }

                    EditableStringList(
                        title: "Bundle ID",
                        placeholder: "com.apple.Safari",
                        items: $rule.bundleIdPatterns
                    )

                    EditableStringList(
                        title: L10n.tr("settings.desktop.bubbles"),
                        placeholder: L10n.tr("settings.desktop.bubble_example"),
                        items: $rule.bubbleTexts
                    )
                }
                .padding(.leading, 4)
            }
        }
        .padding(.vertical, 4)
    }

    private var displayTitle: String {
        let trimmed = rule.category.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L10n.tr("settings.desktop.unnamed") : trimmed
    }

    private var animationBinding: Binding<String> {
        Binding(
            get: { rule.animation },
            set: { rule.animation = $0 }
        )
    }
}

private struct EditableStringList: View {
    let title: String
    let placeholder: String
    @Binding var items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))

            ForEach(Array(items.indices), id: \.self) { index in
                HStack(spacing: 6) {
                    TextField(placeholder, text: binding(for: index))
                        .textFieldStyle(.roundedBorder)

                    Button {
                        removeItem(at: index)
                    } label: {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.red.opacity(0.7))
                    }
                    .buttonStyle(.borderless)
                }
            }

            Button {
                items.append("")
            } label: {
                Label(L10n.tr("settings.desktop.add_action"), systemImage: "plus")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
        }
    }

    private func binding(for index: Int) -> Binding<String> {
        Binding(
            get: {
                guard items.indices.contains(index) else { return "" }
                return items[index]
            },
            set: { newValue in
                guard items.indices.contains(index) else { return }
                items[index] = newValue
            }
        )
    }

    private func removeItem(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        if items.isEmpty {
            items.append("")
        }
    }
}

private struct LanguagePackEditor: View {
    let directory: URL
    let pet: PetProfileItem?
    let onSave: @MainActor (UUID, [String: [String]]?) -> String?
    let onError: (String) -> Void

    @State private var actions: [LanguageActionEntry] = []
    @State private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("settings.language.section"))
                        .font(.subheadline.weight(.semibold))
                    Text(L10n.tr("settings.language.hint"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let pet {
                        Text(String(format: L10n.tr("settings.language.target"), pet.name))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button(L10n.tr("settings.common.save")) {
                    saveManifest()
                }
                .buttonStyle(.borderedProminent)
            }

            if actions.isEmpty {
                Text(L10n.tr("settings.language.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach($actions) { $action in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(action.key)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(Array(action.texts.indices), id: \.self) { index in
                            HStack(spacing: 4) {
                                TextField(L10n.tr("settings.language.bubbles"), text: binding(for: action.id, textIndex: index))
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)

                                Button {
                                    removeText(from: action.id, at: index)
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .foregroundStyle(.red.opacity(0.6))
                                }
                                .buttonStyle(.borderless)
                            }
                        }

                        Button {
                            addText(to: action.id)
                        } label: {
                            Label(L10n.tr("settings.language.add"), systemImage: "plus")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.035))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    }
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 2)
        .task(id: directory) {
            loadManifest()
        }
    }

    private func binding(for actionID: UUID, textIndex: Int) -> Binding<String> {
        Binding(
            get: {
                guard let actionIndex = actions.firstIndex(where: { $0.id == actionID }),
                      actions[actionIndex].texts.indices.contains(textIndex)
                else {
                    return ""
                }
                return actions[actionIndex].texts[textIndex]
            },
            set: { newValue in
                guard let actionIndex = actions.firstIndex(where: { $0.id == actionID }),
                      actions[actionIndex].texts.indices.contains(textIndex)
                else {
                    return
                }
                actions[actionIndex].texts[textIndex] = newValue
            }
        )
    }

    private func loadManifest() {
        do {
            let manifest = try SpritePackLoader.loadManifest(from: directory)
            let templateLanguage = manifest.language ?? [:]
            let mergedLanguage = templateLanguage.merging(pet?.customLanguage ?? [:]) { _, override in override }
            actions = mergedLanguage
                .map { LanguageActionEntry(key: $0.key, texts: $0.value.isEmpty ? [""] : $0.value) }
                .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            statusMessage = nil
        } catch {
            onError(String(format: L10n.tr("settings.language.load_failed"), error.localizedDescription))
        }
    }

    private func saveManifest() {
        let trimmedEntries = actions.map { action in
            LanguageActionEntry(
                id: action.id,
                key: action.key.trimmingCharacters(in: .whitespacesAndNewlines),
                texts: action.texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            )
        }

        if trimmedEntries.contains(where: { $0.key.isEmpty }) {
            onError(L10n.tr("settings.language.action_required"))
            return
        }

        let keys = trimmedEntries.map(\.key)
        if Set(keys).count != keys.count {
            onError(L10n.tr("settings.language.action_duplicate"))
            return
        }

        guard let pet else {
            onError(L10n.tr("settings.language.no_pet"))
            return
        }

        let language = Dictionary(
            uniqueKeysWithValues: trimmedEntries.map { entry in
                let texts = entry.texts.filter { !$0.isEmpty }
                return (entry.key, texts)
            }
        )
        if let error = onSave(pet.id, language.isEmpty ? nil : language) {
            onError(String(format: L10n.tr("settings.language.save_failed"), error))
            return
        }

        statusMessage = L10n.tr("settings.language.saved")
    }

    private func addText(to actionID: UUID) {
        guard let index = actions.firstIndex(where: { $0.id == actionID }) else {
            return
        }
        actions[index].texts.append("")
        statusMessage = nil
    }

    private func removeText(from actionID: UUID, at index: Int) {
        guard let actionIndex = actions.firstIndex(where: { $0.id == actionID }),
              actions[actionIndex].texts.indices.contains(index)
        else {
            return
        }

        actions[actionIndex].texts.remove(at: index)
        if actions[actionIndex].texts.isEmpty {
            actions[actionIndex].texts.append("")
        }
        statusMessage = nil
    }

    private func removeAction(id: UUID) {
        actions.removeAll { $0.id == id }
        statusMessage = nil
    }
}

private struct LanguageActionEntry: Identifiable {
    let id: UUID
    var key: String
    var texts: [String]

    init(id: UUID = UUID(), key: String, texts: [String]) {
        self.id = id
        self.key = key
        self.texts = texts
    }
}

private struct PluginTriggerEditor: View {
    let directory: URL
    let onReloadPlugins: @MainActor () async -> String?
    let onError: (String) -> Void
    let onSaved: () -> Void

    @State private var manifest: EditablePluginManifest?
    @State private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("settings.plugins.rules_title"))
                        .font(.subheadline.weight(.semibold))
                    Text(L10n.tr("settings.plugins.rules_hint"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(L10n.tr("settings.common.save")) {
                    saveManifest()
                }
                .buttonStyle(.borderedProminent)
                .disabled(manifest == nil)
            }

            if manifest != nil {
                ForEach(triggerBindings) { $trigger in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            TextField(L10n.tr("settings.plugins.events"), text: $trigger.event)
                                .textFieldStyle(.roundedBorder)

                            Button {
                                removeTrigger(id: trigger.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }

                        PluginKeyValueEditor(title: L10n.tr("settings.plugins.conditions"), items: $trigger.conditions, keyPlaceholder: "key", valuePlaceholder: "value")

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(L10n.tr("settings.plugins.actions"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)

                                Spacer()

                                Button {
                                    addAction(to: trigger.id)
                                } label: {
                                    Label(L10n.tr("settings.plugins.add_action"), systemImage: "plus")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                            }

                            ForEach($trigger.actions) { $action in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        TextField(L10n.tr("settings.plugins.action_type"), text: $action.type)
                                            .textFieldStyle(.roundedBorder)

                                        Button {
                                            removeAction(triggerID: trigger.id, actionID: action.id)
                                        } label: {
                                            Image(systemName: "minus.circle")
                                        }
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(.red.opacity(0.7))
                                    }

                                    PluginKeyValueEditor(
                                        title: L10n.tr("settings.plugins.params"),
                                        items: $action.params,
                                        keyPlaceholder: L10n.tr("settings.plugins.field"),
                                        valuePlaceholder: L10n.tr("settings.plugins.value")
                                    )
                                }
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.primary.opacity(0.04))
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.035))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    }
                }

                Button {
                    addTrigger()
                } label: {
                    Label(L10n.tr("settings.plugins.add_rule"), systemImage: "plus")
                        .font(.subheadline)
                }
                .buttonStyle(.borderless)
            } else {
                Text(L10n.tr("settings.plugins.no_manifest"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 2)
        .task(id: directory) {
            loadManifest()
        }
    }

    private func loadManifest() {
        do {
            let manifestURL = directory.appendingPathComponent("plugin.json", isDirectory: false)
            let data = try Data(contentsOf: manifestURL)
            manifest = try JSONDecoder().decode(EditablePluginManifest.self, from: data)
            statusMessage = nil
        } catch {
            manifest = nil
            onError(String(format: L10n.tr("settings.plugins.rules_load_failed"), error.localizedDescription))
        }
    }

    private func saveManifest() {
        guard var manifest else {
            return
        }

        manifest.triggers = manifest.triggers.map { trigger in
            var normalized = trigger
            normalized.event = trigger.event.trimmingCharacters(in: .whitespacesAndNewlines)
            normalized.conditions = trigger.conditions.map { item in
                EditableKeyValueItem(id: item.id, key: item.key.trimmingCharacters(in: .whitespacesAndNewlines), value: item.value.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            normalized.actions = trigger.actions.map { action in
                EditablePluginAction(
                    id: action.id,
                    type: action.type.trimmingCharacters(in: .whitespacesAndNewlines),
                    params: action.params.map {
                        EditableKeyValueItem(
                            id: $0.id,
                            key: $0.key.trimmingCharacters(in: .whitespacesAndNewlines),
                            value: $0.value.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                    }
                )
            }
            return normalized
        }

        guard !manifest.triggers.contains(where: { $0.event.isEmpty }) else {
            onError(L10n.tr("settings.plugins.event_required"))
            return
        }

        do {
            let pluginManifest = try manifest.toPluginManifest()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(pluginManifest)
            try data.write(to: directory.appendingPathComponent("plugin.json"), options: .atomic)

            Task { @MainActor in
                if let error = await onReloadPlugins() {
                    onError(error)
                    return
                }

                statusMessage = L10n.tr("settings.plugins.rules_saved")
                onSaved()
                loadManifest()
            }
        } catch {
            onError(String(format: L10n.tr("settings.plugins.rules_save_failed"), error.localizedDescription))
        }
    }

    private var triggerBindings: Binding<[EditableTriggerRule]> {
        Binding(
            get: { manifest?.triggers ?? [] },
            set: { newValue in
                manifest?.triggers = newValue
            }
        )
    }

    private func addTrigger() {
        guard var manifest else {
            return
        }
        manifest.triggers.append(EditableTriggerRule(event: "", conditions: [EditableKeyValueItem()], actions: [EditablePluginAction(type: "", params: [EditableKeyValueItem()])]))
        self.manifest = manifest
        statusMessage = nil
    }

    private func removeTrigger(id: UUID) {
        guard var manifest else {
            return
        }
        manifest.triggers.removeAll { $0.id == id }
        self.manifest = manifest
        statusMessage = nil
    }

    private func addAction(to triggerID: UUID) {
        guard var manifest,
              let index = manifest.triggers.firstIndex(where: { $0.id == triggerID })
        else {
            return
        }
        manifest.triggers[index].actions.append(EditablePluginAction(type: "", params: [EditableKeyValueItem()]))
        self.manifest = manifest
        statusMessage = nil
    }

    private func removeAction(triggerID: UUID, actionID: UUID) {
        guard var manifest,
              let triggerIndex = manifest.triggers.firstIndex(where: { $0.id == triggerID })
        else {
            return
        }
        manifest.triggers[triggerIndex].actions.removeAll { $0.id == actionID }
        self.manifest = manifest
        statusMessage = nil
    }
}

private struct PluginKeyValueEditor: View {
    let title: String
    @Binding var items: [EditableKeyValueItem]
    let keyPlaceholder: String
    let valuePlaceholder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    items.append(EditableKeyValueItem())
                } label: {
                    Label(L10n.tr("settings.plugins.add"), systemImage: "plus")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
            }

            ForEach(Array(items.indices), id: \.self) { index in
                HStack(spacing: 6) {
                    TextField(keyPlaceholder, text: $items[index].key)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                    TextField(valuePlaceholder, text: $items[index].value)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                    Button {
                        items.remove(at: index)
                        if items.isEmpty {
                            items.append(EditableKeyValueItem())
                        }
                    } label: {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.red.opacity(0.7))
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }
}

private struct EditablePluginManifest: Codable {
    var id: String
    var name: String
    var version: String
    var description: String
    var capabilities: [String]
    var triggers: [EditableTriggerRule]

    func toPluginManifest() throws -> PersistedPluginManifest {
        let triggers = try triggers.map { trigger in
            let conditions = try normalizedDictionary(from: trigger.conditions)

            let actions = try trigger.actions.map { action in
                let type = action.type.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !type.isEmpty else {
                    throw PluginEditorError.emptyActionType
                }

                let params = try normalizedDictionary(from: action.params)

                return PersistedPluginAction(type: type, params: params)
            }

            return PersistedTriggerRule(
                event: trigger.event,
                conditions: conditions,
                actions: actions
            )
        }

        return PersistedPluginManifest(
            id: id,
            name: name,
            version: version,
            description: description,
            capabilities: capabilities,
            triggers: triggers
        )
    }

    private func normalizedDictionary(from items: [EditableKeyValueItem]) throws -> [String: String] {
        var result: [String: String] = [:]
        for item in items {
            let key = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty {
                if value.isEmpty {
                    continue
                }
                throw PluginEditorError.emptyKey
            }
            if result[key] != nil {
                throw PluginEditorError.duplicateKey(key)
            }
            result[key] = value
        }
        return result
    }
}

private struct EditableTriggerRule: Identifiable, Codable {
    let id: UUID
    var event: String
    var conditions: [EditableKeyValueItem]
    var actions: [EditablePluginAction]

    init(id: UUID = UUID(), event: String, conditions: [EditableKeyValueItem], actions: [EditablePluginAction]) {
        self.id = id
        self.event = event
        self.conditions = conditions.isEmpty ? [EditableKeyValueItem()] : conditions
        self.actions = actions
    }

    private enum CodingKeys: String, CodingKey {
        case event
        case conditions
        case actions
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        event = try container.decode(String.self, forKey: .event)
        let conditions = try container.decode([String: String].self, forKey: .conditions)
        self.conditions = conditions.isEmpty ? [EditableKeyValueItem()] : conditions.keys.sorted().map {
            EditableKeyValueItem(key: $0, value: conditions[$0] ?? "")
        }
        let actions = try container.decode([EditablePluginAction].self, forKey: .actions)
        self.actions = actions.isEmpty ? [EditablePluginAction(type: "", params: [EditableKeyValueItem()])] : actions
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(event, forKey: .event)
        var encodedConditions: [String: String] = [:]
        for item in conditions {
            let key = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            encodedConditions[key] = item.value
        }
        try container.encode(encodedConditions, forKey: .conditions)
        try container.encode(actions, forKey: .actions)
    }
}

private struct EditablePluginAction: Identifiable, Codable {
    let id: UUID
    var type: String
    var params: [EditableKeyValueItem]

    init(id: UUID = UUID(), type: String, params: [EditableKeyValueItem]) {
        self.id = id
        self.type = type
        self.params = params.isEmpty ? [EditableKeyValueItem()] : params
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicCodingKey.self)
        id = UUID()
        type = try container.decode(String.self, forKey: DynamicCodingKey("type"))

        var params: [EditableKeyValueItem] = []
        for key in container.allKeys.sorted(by: { $0.stringValue < $1.stringValue }) where key.stringValue != "type" {
            params.append(EditableKeyValueItem(key: key.stringValue, value: try container.decode(String.self, forKey: key)))
        }
        self.params = params.isEmpty ? [EditableKeyValueItem()] : params
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: DynamicCodingKey.self)
        try container.encode(type, forKey: DynamicCodingKey("type"))
        for item in params {
            let key = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            try container.encode(item.value, forKey: DynamicCodingKey(key))
        }
    }
}

private struct EditableKeyValueItem: Identifiable, Codable {
    let id: UUID
    var key: String
    var value: String

    init(id: UUID = UUID(), key: String = "", value: String = "") {
        self.id = id
        self.key = key
        self.value = value
    }
}

private struct PersistedPluginManifest: Codable {
    let id: String
    let name: String
    let version: String
    let description: String
    let capabilities: [String]
    let triggers: [PersistedTriggerRule]
}

private struct PersistedTriggerRule: Codable {
    let event: String
    let conditions: [String: String]
    let actions: [PersistedPluginAction]
}

private struct PersistedPluginAction: Codable {
    let type: String
    let params: [String: String]

    init(type: String, params: [String: String]) {
        self.type = type
        self.params = params
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicCodingKey.self)
        type = try container.decode(String.self, forKey: DynamicCodingKey("type"))
        var params: [String: String] = [:]
        for key in container.allKeys where key.stringValue != "type" {
            params[key.stringValue] = try container.decode(String.self, forKey: key)
        }
        self.params = params
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: DynamicCodingKey.self)
        try container.encode(type, forKey: DynamicCodingKey("type"))
        for key in params.keys.sorted() {
            try container.encode(params[key], forKey: DynamicCodingKey(key))
        }
    }
}

private struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init(_ stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(stringValue: String) {
        self.init(stringValue)
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

private enum PluginEditorError: LocalizedError {
    case emptyKey
    case emptyActionType
    case duplicateKey(String)

    var errorDescription: String? {
        switch self {
        case .emptyKey:
            return L10n.tr("settings.plugins.key_required")
        case .emptyActionType:
            return L10n.tr("settings.plugins.type_required")
        case .duplicateKey(let key):
            return String(format: L10n.tr("settings.plugins.duplicate_key"), key)
        }
    }
}

private struct StorageManagementSection: View {
    let summary: String
    let onRefresh: () async -> String
    let onMaintain: () async -> String
    @State private var message: String?
    @State private var isWorking = false

    var body: some View {
        Section(L10n.tr("settings.storage.section")) {
            Text(summary).font(.caption).foregroundStyle(.secondary)
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(L10n.tr("settings.storage.refresh")) {
                    Task { @MainActor in
                        guard !isWorking else { return }
                        isWorking = true
                        message = await onRefresh()
                        isWorking = false
                    }
                }
                Button(L10n.tr("settings.storage.tidy")) {
                    Task { @MainActor in
                        guard !isWorking else { return }
                        isWorking = true
                        message = await onMaintain()
                        isWorking = false
                    }
                }
                if isWorking {
                    ProgressView().controlSize(.small)
                }
            }
            .disabled(isWorking)
        }
    }
}
