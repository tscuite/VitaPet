import Localization

enum SettingsScope: String, CaseIterable, Identifiable {
    case all
    case pet
    case sprite
    case awareness
    case ai
    case notifications
    case plugins
    case capability

    static let initial: SettingsScope = .pet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L10n.tr("settings.scope.all")
        case .pet: return L10n.tr("settings.scope.pet")
        case .sprite: return L10n.tr("settings.scope.sprite")
        case .awareness: return L10n.tr("settings.scope.awareness")
        case .ai: return "AI"
        case .notifications: return L10n.tr("settings.scope.notifications")
        case .plugins: return L10n.tr("settings.scope.plugins")
        case .capability: return L10n.tr("settings.scope.capability")
        }
    }

    /// SF Symbol used for the sidebar entry and the scope picker.
    var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .pet: return "pawprint.fill"
        case .sprite: return "paintpalette"
        case .awareness: return "eye"
        case .ai: return "sparkles"
        case .notifications: return "bell.fill"
        case .plugins: return "puzzlepiece.extension"
        case .capability: return "lock.shield"
        }
    }

    func includes(_ section: SettingsScope) -> Bool {
        self == .all || self == section
    }
}
