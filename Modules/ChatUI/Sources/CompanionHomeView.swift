import AppKit
import Localization
import RenderEngine
import SwiftUI

public struct CompanionPet: Identifiable {
    public let id: UUID
    public let name: String
    public let packDirectory: URL?
    public let happiness: Int
    public let progress: CompanionProgress

    public init(id: UUID, name: String, packDirectory: URL?, happiness: Int, progress: CompanionProgress) {
        self.id = id
        self.name = name
        self.packDirectory = packDirectory
        self.happiness = happiness
        self.progress = progress
    }
}

public struct CompanionFocusState {
    public let status: String
    public let isIdle: Bool
    public let isPaused: Bool
    public let remaining: Int
    public let duration: Int

    public init(status: String, isIdle: Bool, isPaused: Bool, remaining: Int, duration: Int) {
        self.status = status
        self.isIdle = isIdle
        self.isPaused = isPaused
        self.remaining = remaining
        self.duration = duration
    }
}

/// Uses the existing pet previews, games and focus controller, rather than a second simulation.
@MainActor
public struct CompanionHomeView: View {
    let loadPets: @MainActor () throws -> [CompanionPet]
    let onCare: @MainActor (UUID, CareAction) async throws -> String
    let onChat: @MainActor (UUID) -> Void
    let focusState: @MainActor () -> CompanionFocusState
    let onToggleFocus: @MainActor () -> Void
    let onResetFocus: @MainActor () -> Void
    let availableGames: @MainActor () -> [String]
    let onStartGame: @MainActor (String) -> Void
    @State private var pets: [CompanionPet] = []
    @State private var selectedPetID: UUID?
    @State private var feedback: String?
    @State private var actionFailed = false
    @State private var loadError: String?
    @State private var isCaring = false
    @State private var showAllJournal = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        selectedPetID: UUID? = nil,
        loadPets: @escaping @MainActor () throws -> [CompanionPet],
        onCare: @escaping @MainActor (UUID, CareAction) async throws -> String,
        onChat: @escaping @MainActor (UUID) -> Void,
        focusState: @escaping @MainActor () -> CompanionFocusState,
        onToggleFocus: @escaping @MainActor () -> Void,
        onResetFocus: @escaping @MainActor () -> Void,
        availableGames: @escaping @MainActor () -> [String],
        onStartGame: @escaping @MainActor (String) -> Void
    ) {
        _selectedPetID = State(initialValue: selectedPetID)
        self.loadPets = loadPets
        self.onCare = onCare
        self.onChat = onChat
        self.focusState = focusState
        self.onToggleFocus = onToggleFocus
        self.onResetFocus = onResetFocus
        self.availableGames = availableGames
        self.onStartGame = onStartGame
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let loadError {
                    loadErrorCard(loadError)
                }
                if let pet = pets.first(where: { $0.id == selectedPetID }) {
                    // Only the clock-dependent tiles tick; achievements and the journal do not.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(alignment: .leading, spacing: 18) {
                            petSummary(pet, at: context.date)
                            careButtons(pet, at: context.date)
                            if let feedback {
                                feedbackBanner(feedback)
                            }
                            HStack(alignment: .top, spacing: 18) {
                                dailyGoals(pet, at: context.date)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                focusPanel
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    achievements(pet)
                    journal(pet)
                } else if loadError == nil {
                    ContentUnavailableView(L10n.tr("home.empty"), systemImage: "pawprint", description: Text(L10n.tr("home.empty_hint")))
                }
                Text(L10n.tr("home.local_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            .padding(28)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("companion.home")
        .task {
            reload()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                reload()
            }
        }
        .onChange(of: selectedPetID) { _, _ in feedback = nil }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("home.title"))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text(L10n.tr("home.subtitle"))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if pets.count > 1 {
                Picker(L10n.tr("home.pet"), selection: $selectedPetID) {
                    ForEach(pets) { pet in
                        Text(pet.name).tag(Optional(pet.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 180)
            }
        }
        .padding(.bottom, 4)
    }

    private func loadErrorCard(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 20))
                .foregroundStyle(.yellow)
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L10n.tr("home.retry"), action: reload)
                .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quinary))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.yellow.opacity(0.25)))
    }

    // MARK: Pet summary

    private func petSummary(_ pet: CompanionPet, at now: Date) -> some View {
        let needs = pet.progress.needs(at: now)
        return HStack(spacing: 24) {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.18), Color.accentColor.opacity(0.04)],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                    SpritePackPreviewView(packDirectory: pet.packDirectory, previewSize: 112)
                        .frame(width: 112, height: 112)
                }
                .frame(width: 140, height: 140)
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
                .accessibilityLabel(pet.name)
                streakChip(pet, at: now)
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text(pet.name)
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                    Text(String(format: L10n.tr("home.level"), pet.progress.level))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    Spacer()
                    Button { onChat(pet.id) } label: {
                        Label(L10n.menuChat, systemImage: "bubble.left")
                    }
                    .controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 5) {
                    HomeGauge(value: Double(pet.progress.levelExperience), tint: .accentColor, height: 10)
                        .accessibilityLabel(L10n.tr("home.bond"))
                        .accessibilityValue(String(format: L10n.tr("home.experience"), pet.progress.levelExperience))
                    Text(String(format: L10n.tr("home.experience"), pet.progress.levelExperience))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 16) {
                    needMeter("home.fullness", symbol: "carrot.fill", value: needs.fullness, color: .orange)
                    needMeter("home.energy", symbol: "bolt.fill", value: needs.energy, color: .teal)
                    needMeter("home.mood", symbol: "heart.fill", value: pet.happiness, color: .pink)
                }
            }
        }
        .padding(20)
        .background(cardShape)
    }

    private func streakChip(_ pet: CompanionPet, at now: Date) -> some View {
        let streak = pet.progress.currentStreak(at: now)
        return HStack(spacing: 5) {
            Image(systemName: "flame.fill")
                .font(.system(size: 11))
                .foregroundStyle(streak > 0 ? .orange : .secondary)
            Text(String(format: L10n.tr("home.streak"), streak))
                .font(.caption)
                .monospacedDigit()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(.quinary))
        .accessibilityElement(children: .combine)
    }

    private func needMeter(_ key: String, symbol: String, value: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.14)))
                Text(L10n.tr(key))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("\(value)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(value >= 40 ? Color.primary : value >= 25 ? Color.orange : Color.red)
            }
            HomeGauge(value: Double(value), tint: color, height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr(key))
        .accessibilityValue("\(value) / 100")
    }

    // MARK: Care

    private func careButtons(_ pet: CompanionPet, at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("home.care_title", systemImage: "pawprint")
            HStack(spacing: 12) {
                ForEach(CareAction.allCases, id: \.self) { action in
                    let cooldown = pet.progress.cooldown(for: action, at: now)
                    let tired = action == .play && pet.progress.needs(at: now).energy < 30
                    Button { perform(action, for: pet) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: action.symbol)
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(action.tint)
                                .frame(width: 42, height: 42)
                                .background(Circle().fill(action.tint.opacity(0.13)))
                            Text(action.title)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                            Text(cooldown > 0 ? String(format: L10n.tr("home.cooldown_short"), cooldown)
                                 : tired ? L10n.tr("home.rest_first") : L10n.tr("home.action.\(action.rawValue).hint"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .opacity(cooldown > 0 ? 0.5 : 1)
                    }
                    .buttonStyle(HomeTileButtonStyle(reduceMotion: reduceMotion))
                    .disabled(cooldown > 0 || tired || loadError != nil || isCaring)
                    .accessibilityIdentifier("home.care.\(action.rawValue)")
                    .accessibilityHint(cooldown > 0 ? String(format: L10n.tr("home.cooldown_short"), cooldown)
                                       : tired ? L10n.tr("home.rest_first") : L10n.tr("home.action.\(action.rawValue).hint"))
                }
            }
        }
        .padding(20)
        .background(cardShape)
    }

    private func feedbackBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: actionFailed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(actionFailed ? Color.red : Color.green)
            Text(message)
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill((actionFailed ? Color.red : Color.green).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder((actionFailed ? Color.red : Color.green).opacity(0.22))
        )
        .accessibilityIdentifier("home.feedback")
    }

    // MARK: Daily goals

    private func dailyGoals(_ pet: CompanionPet, at now: Date) -> some View {
        let completed = pet.progress.actionsToday(at: now)
        let allDone = completed.count == CareAction.allCases.count
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("home.daily", systemImage: "flag.fill")
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: CGFloat(completed.count) / 4)
                        .stroke((allDone ? Color.green : Color.accentColor).gradient,
                                style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(completed.count)/4")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                .frame(width: 52, height: 52)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.tr("home.daily"))
                .accessibilityValue("\(completed.count) / 4")
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(CareAction.allCases, id: \.self) { action in
                        let done = completed.contains(action)
                        HStack(spacing: 7) {
                            Image(systemName: done ? "checkmark.circle.fill" : action.symbol)
                                .font(.system(size: 13))
                                .foregroundStyle(done ? Color.green : Color.secondary.opacity(0.6))
                            Text(action.title)
                                .font(.callout)
                                .strikethrough(done, color: .secondary)
                            Spacer()
                            Text(done ? L10n.tr("home.done") : "+10 XP")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(done ? Color.green : Color.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Label(
                L10n.tr(allDone ? "home.daily_complete" : "home.daily_hint"),
                systemImage: allDone ? "party.popper.fill" : "sparkles"
            )
            .font(.caption)
            .foregroundStyle(allDone ? Color.green : Color.secondary)
        }
        .padding(20)
        .background(cardShape)
    }

    // MARK: Focus & games

    private var focusPanel: some View {
        let focus = focusState()
        let games = availableGames()
        let elapsed = max(0, focus.duration - focus.remaining)
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("home.together", systemImage: "timer")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !focus.isIdle {
                    Text(Self.focusClock(focus.remaining))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(focus.isPaused ? Color.secondary : Color.accentColor)
                } else {
                    Label(focus.status, systemImage: "timer")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                }
                Spacer()
                if !focus.isIdle && focus.isPaused {
                    Text(L10n.tr("home.focus_paused"))
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.quinary))
                }
            }
            if !focus.isIdle {
                HomeGauge(value: Double(elapsed), total: Double(max(1, focus.duration)), tint: focus.isPaused ? .secondary : .accentColor, height: 8)
                    .accessibilityLabel(L10n.tr("home.together"))
                    .accessibilityValue(Self.focusClock(focus.remaining))
            }
            Text(L10n.tr("home.focus_hint"))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button(focus.isIdle ? L10n.menuPomodoroStart : focus.isPaused ? L10n.menuPomodoroResume : L10n.menuPomodoroPause, action: onToggleFocus)
                    .buttonStyle(.borderedProminent)
                if !focus.isIdle {
                    Button(L10n.menuPomodoroReset, action: onResetFocus)
                }
                Spacer(minLength: 0)
                Menu {
                    ForEach(games, id: \.self) { game in
                        Button(game) { onStartGame(game) }
                    }
                } label: {
                    Label(L10n.menuMiniGames, systemImage: "gamecontroller")
                }
                .fixedSize()
                .disabled(games.isEmpty)
            }
            .controlSize(.small)
        }
        .padding(20)
        .background(cardShape)
    }

    private static func focusClock(_ remaining: Int) -> String {
        String(format: "%02d:%02d", remaining / 60, remaining % 60)
    }

    // MARK: Achievements

    private func achievements(_ pet: CompanionProgress) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("home.achievements", systemImage: "rosette")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 14) {
                ForEach(CompanionBadge.allCases, id: \.self) { badge in
                    let unlocked = pet.badges.contains(badge)
                    VStack(spacing: 9) {
                        ZStack {
                            Circle()
                                .fill(unlocked ? AnyShapeStyle(Color.accentColor.opacity(0.14)) : AnyShapeStyle(Color.primary.opacity(0.05)))
                                .frame(width: 54, height: 54)
                            Image(systemName: unlocked ? "rosette" : "lock.circle")
                                .font(.system(size: 24))
                                .foregroundStyle(unlocked ? Color.accentColor : Color.secondary)
                        }
                        Text(L10n.tr("home.badge.\(badge.rawValue)"))
                            .font(.callout.weight(.semibold))
                        Text(L10n.tr("home.badge.\(badge.rawValue).hint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(L10n.tr(unlocked ? "home.unlocked" : "home.locked"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(unlocked ? Color.accentColor : Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(unlocked ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05)))
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 150)
                    .padding(.vertical, 12)
                    .opacity(unlocked ? 1 : 0.75)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(20)
        .background(cardShape)
    }

    private func achievements(_ pet: CompanionPet) -> some View {
        achievements(pet.progress)
    }

    // MARK: Journal

    private func journal(_ pet: CompanionPet) -> some View {
        let entries = Array(pet.progress.journal.prefix(showAllJournal ? 60 : 12))
        let groups = Self.journalGroups(entries)
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("home.journal", systemImage: "book.fill")
            if entries.isEmpty {
                Label(L10n.tr("home.journal_empty"), systemImage: "book.closed")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            ForEach(group.entries) { entry in
                                journalRow(entry)
                            }
                        }
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(Color.primary.opacity(0.07))
                                .frame(width: 1.5)
                        }
                    }
                }
                if pet.progress.journal.count > 12 {
                    Button(L10n.tr(showAllJournal ? "home.journal_less" : "home.journal_more")) {
                        showAllJournal.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            }
        }
        .padding(20)
        .background(cardShape)
    }

    private func journalRow(_ entry: CareEntry) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(entry.action.tint)
                .frame(width: 7, height: 7)
                .frame(width: 14)
            Text(L10n.tr("home.entry.\(entry.action.rawValue)"))
                .font(.callout)
            if entry.experience > 0 {
                Text("+\(entry.experience) XP")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
            }
            Spacer()
            Text(entry.date, format: .dateTime.hour().minute())
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private static func journalGroups(_ entries: [CareEntry], calendar: Calendar = .current) -> [(title: String, entries: [CareEntry])] {
        var groups: [(String, [CareEntry])] = []
        for entry in entries {
            let title: String
            if calendar.isDateInToday(entry.date) {
                title = L10n.tr("home.journal_today")
            } else if calendar.isDateInYesterday(entry.date) {
                title = L10n.tr("home.journal_yesterday")
            } else {
                title = entry.date.formatted(.dateTime.month().day())
            }
            if var last = groups.last, last.0 == title {
                last.1.append(entry)
                groups[groups.count - 1] = last
            } else {
                groups.append((title, [entry]))
            }
        }
        return groups
    }

    // MARK: Shared pieces

    /// Primary.opacity keeps the card readable in both appearances without
    /// depending on dynamic NSColor resolution (slightly inset in light,
    /// lifted in dark), with a hairline border for definition.
    private var cardShape: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color.primary.opacity(0.045))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08))
            )
    }

    private func sectionTitle(_ key: String, systemImage: String) -> some View {
        Label(L10n.tr(key), systemImage: systemImage)
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .labelStyle(.titleAndIcon)
    }

    private func perform(_ action: CareAction, for pet: CompanionPet) {
        guard !isCaring else { return }
        isCaring = true
        Task { @MainActor in
            defer { isCaring = false }
            do {
                let response = try await onCare(pet.id, action)
                if selectedPetID == pet.id {
                    feedback = response
                    actionFailed = false
                }
                reload()
            } catch {
                if selectedPetID == pet.id {
                    feedback = error.localizedDescription
                    actionFailed = true
                }
            }
        }
    }

    private func reload() {
        do {
            pets = try loadPets()
            if !pets.contains(where: { $0.id == selectedPetID }) { selectedPetID = pets.first?.id }
            loadError = nil
        } catch {
            loadError = L10n.tr("home.load_error")
        }
    }
}

// MARK: - Reusable presentation pieces

/// A chunky rounded gauge that reads at a glance; provides no own accessibility
/// (callers label it) and clamps out-of-range values.
struct HomeGauge: View {
    let value: Double
    var total: Double = 100
    let tint: Color
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule()
                    .fill(tint.gradient)
                    .frame(width: fraction > 0 ? max(height, geo.size.width * fraction) : 0)
            }
        }
        .frame(height: height)
    }

    private var fraction: CGFloat {
        guard total > 0 else { return 0 }
        return CGFloat(min(1, max(0, value / total)))
    }
}

/// Press feedback for the care tiles; drops the scale effect when Reduce Motion is on.
struct HomeTileButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07))
            )
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

private extension CareAction {
    var title: String { L10n.tr("home.action.\(rawValue)") }
    var symbol: String {
        switch self {
        case .feed: return "carrot.fill"
        case .play: return "tennisball.fill"
        case .pat: return "hand.raised.fingers.spread.fill"
        case .rest: return "moon.zzz.fill"
        }
    }
    var tint: Color {
        switch self {
        case .feed: return .orange
        case .play: return .green
        case .pat: return .pink
        case .rest: return .indigo
        }
    }
}
