import Foundation
import Localization
import UsageMonitor

/// Presentation uses consumed quota throughout; unknown values never become zero.
enum UsagePresentation {
    static func fraction(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }

    static func percent(_ value: Double?) -> String {
        guard let value = fraction(value) else { return "—" }
        let text = UsagePercent.text(for: value)
        return text == "—" ? text : text + "%"
    }

    static func detail(_ value: String) -> String {
        value.replacingOccurrences(of: UsageFailure.googleUnavailable.errorDescription!, with: L10n.tr("usage.google_unavailable"))
            .replacingOccurrences(of: UsageFailure.localUsageUnavailable.errorDescription!, with: L10n.tr("usage.spend.unavailable"))
            .replacingOccurrences(of: "Last successful reading (cached).", with: L10n.tr("usage.cached_reading"))
            .replacingOccurrences(of: "Copilot uses token-based billing; this endpoint reported no quota percentage.", with: L10n.tr("usage.copilot.token_billing"))
            .replacingOccurrences(of: "Copilot reported unlimited quotas; no quota percentage is available.", with: L10n.tr("usage.copilot.unlimited"))
            .replacingOccurrences(of: "Copilot did not report a usable quota limit or percentage.", with: L10n.tr("usage.copilot.no_quota"))
    }

    static func status(_ status: UsageReadingStatus) -> String {
        L10n.tr("usage.status.\(status.rawValue)")
    }

    static func calendarCosts(_ spend: UsageCalendarSpend?, now: Date, calendar: Calendar = .current)
        -> (today: String?, month: String?) {
        let dayStart = calendar.startOfDay(for: now)
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? dayStart
        let today = spend?.dayStart == dayStart ? spend?.today.usd : nil
        let month = spend?.monthStart == monthStart ? spend?.monthToDate.usd : nil
        func text(_ usd: Decimal?) -> String? {
            guard let usd, !usd.isNaN, usd >= 0 else { return nil }
            if usd > 0, usd < Decimal(1) / 100 { return "<$0.01" }
            return String(format: "$%.2f", NSDecimalNumber(decimal: usd).doubleValue)
        }
        return (text(today), text(month))
    }

    static func symbol(_ provider: UsageProviderID) -> String {
        switch provider {
        case .codex: "command"
        case .claude: "sun.max"
        case .glm: "sparkles"
        case .copilot: "eyeglasses"
        case .ollama: "hare"
        case .deepseek: "water.waves"
        case .minimax: "waveform"
        }
    }

    static func countdown(to date: Date, now: Date) -> String {
        let minutes = ceil(date.timeIntervalSince(now) / 60)
        guard minutes > 0 else { return L10n.tr("usage.reset_due") }
        let hours = floor(minutes / 60)
        return String(format: L10n.tr("usage.reset_countdown"), Int(hours), Int(minutes.truncatingRemainder(dividingBy: 60)))
    }
}
