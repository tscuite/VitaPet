import Foundation
import Observation

@MainActor
@Observable
public final class StatisticsViewModel {
    public struct MoodPoint: Identifiable {
        public let id = UUID()
        public let timestamp: Date
        public let happiness: Int
        public let petName: String

        public init(timestamp: Date, happiness: Int, petName: String) {
            self.timestamp = timestamp
            self.happiness = happiness
            self.petName = petName
        }
    }

    public struct BehaviorCount: Identifiable {
        public let id = UUID()
        public let state: String
        public let count: Int
        public let petName: String

        public init(state: String, count: Int, petName: String) {
            self.state = state
            self.count = count
            self.petName = petName
        }
    }

    public struct DailyInteraction: Identifiable {
        public let id = UUID()
        public let date: String
        public let clicks: Int
        public let interactions: Int
        public let games: Int

        public init(date: String, clicks: Int, interactions: Int, games: Int) {
            self.date = date
            self.clicks = clicks
            self.interactions = interactions
            self.games = games
        }
    }

    /// Sentinel state used by topBehaviors for the aggregated tail row.
    public static let otherBehaviorState = "other"

    public private(set) var moodHistory: [MoodPoint] = []
    public private(set) var behaviorCounts: [BehaviorCount] = []
    public private(set) var dailyInteractions: [DailyInteraction] = []
    public private(set) var isLoading = false
    public var selectedDays: Int = 7

    private var loadMoodHistory: @Sendable (String?, Int) async throws -> [(timestamp: Date, happiness: Int, petName: String)]
    private var loadBehaviorCounts: @Sendable (Int) async throws -> [(state: String, count: Int, petName: String)]
    private var loadDailyInteractions: @Sendable (Int) async throws -> [(date: String, clicks: Int, interactions: Int, games: Int)]

    public init(
        selectedDays: Int = 7,
        loadMoodHistory: @escaping @Sendable (String?, Int) async throws -> [(timestamp: Date, happiness: Int, petName: String)] = { _, _ in [] },
        loadBehaviorCounts: @escaping @Sendable (Int) async throws -> [(state: String, count: Int, petName: String)] = { _ in [] },
        loadDailyInteractions: @escaping @Sendable (Int) async throws -> [(date: String, clicks: Int, interactions: Int, games: Int)] = { _ in [] }
    ) {
        self.selectedDays = selectedDays
        self.loadMoodHistory = loadMoodHistory
        self.loadBehaviorCounts = loadBehaviorCounts
        self.loadDailyInteractions = loadDailyInteractions
    }

    public func configure(
        loadMoodHistory: @escaping @Sendable (String?, Int) async throws -> [(timestamp: Date, happiness: Int, petName: String)],
        loadBehaviorCounts: @escaping @Sendable (Int) async throws -> [(state: String, count: Int, petName: String)],
        loadDailyInteractions: @escaping @Sendable (Int) async throws -> [(date: String, clicks: Int, interactions: Int, games: Int)]
    ) {
        self.loadMoodHistory = loadMoodHistory
        self.loadBehaviorCounts = loadBehaviorCounts
        self.loadDailyInteractions = loadDailyInteractions
    }

    public func refresh() async {
        guard !isLoading else {
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            async let moodRows = loadMoodHistory(nil, selectedDays)
            async let behaviorRows = loadBehaviorCounts(selectedDays)
            async let interactionRows = loadDailyInteractions(selectedDays)

            moodHistory = Self.bucketMood(
                try await moodRows.map {
                    MoodPoint(timestamp: $0.timestamp, happiness: $0.happiness, petName: $0.petName)
                },
                days: selectedDays
            )
            behaviorCounts = Self.topBehaviors(
                try await behaviorRows.map {
                    BehaviorCount(state: $0.state, count: $0.count, petName: $0.petName)
                },
                limit: 8
            )
            dailyInteractions = try await interactionRows.map {
                DailyInteraction(
                    date: $0.date,
                    clicks: $0.clicks,
                    interactions: $0.interactions,
                    games: $0.games
                )
            }
        } catch {
            moodHistory = []
            behaviorCounts = []
            dailyInteractions = []
        }
    }

    /// A month of moodChange events is thousands of raw samples; rendering them as
    /// individual points turns the line into noise. Average per interval instead:
    /// hourly for the 7-day window, every 6 hours for 30 days (at most ~170 points).
    public static func bucketMood(_ points: [MoodPoint], days: Int, calendar: Calendar = .current) -> [MoodPoint] {
        let interval: TimeInterval = days > 7 ? 6 * 3600 : 3600
        let anchor = calendar.startOfDay(for: Date()).timeIntervalSince1970
        var buckets: [KEY: (sum: Int, count: Int)] = [:]
        struct KEY: Hashable {
            let slot: Int
            let petName: String
        }
        for point in points {
            let slot = Int((point.timestamp.timeIntervalSince1970 - anchor) / interval)
            let key = KEY(slot: slot, petName: point.petName)
            let existing = buckets[key] ?? (0, 0)
            buckets[key] = (existing.sum + point.happiness, existing.count + 1)
        }
        return buckets
            .map { key, value -> MoodPoint in
                MoodPoint(
                    timestamp: Date(timeIntervalSince1970: anchor + TimeInterval(key.slot) * interval),
                    happiness: value.sum / max(1, value.count),
                    petName: key.petName
                )
            }
            .sorted { $0.timestamp < $1.timestamp }
    }

    /// Behavior data is extremely long-tailed (idle alone dwarfs everything); show the
    /// top "limit" behaviors and fold the rest into a single other-row per pet.
    public static func topBehaviors(_ counts: [BehaviorCount], limit: Int) -> [BehaviorCount] {
        let ranked = counts.sorted { $0.count > $1.count }
        let kept = Set(ranked.prefix(limit).map(\.state))
        var result = ranked.filter { kept.contains($0.state) }
        let tail = ranked.filter { !kept.contains($0.state) }
        if !tail.isEmpty {
            let otherByPet = Dictionary(grouping: tail, by: \.petName)
                .mapValues { rows in rows.reduce(0) { $0 + $1.count } }
            result.append(contentsOf: otherByPet
                .sorted { $0.key < $1.key }
                .map { BehaviorCount(state: otherBehaviorState, count: $0.value, petName: $0.key) })
        }
        return result.sorted { $0.count > $1.count }
    }
}
