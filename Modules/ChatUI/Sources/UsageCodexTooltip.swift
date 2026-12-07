// CodeNotch 1.20.0 / 6e8b0f8 TooltipCard header, rows, metrics, resets and daily chart (MIT).
import SwiftUI
import Localization
import UsageMonitor

private struct UsageTooltipHeader<Mark: View>: View {
    let title: String
    /// The account's named tier, when the provider publishes one.
    var subtitle: String?
    /// Sits on the header's own line, so saying when a reading was taken costs
    /// the card no extra height.
    var note: String?
    @ViewBuilder let mark: Mark
    @Environment(\.tooltipSecondaryInk) private var secondaryInk

    var body: some View {
        HStack(alignment: .center, spacing: UsageTooltipLayout.headerGap) {
            mark
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text(title)
                        .font(UsageTooltipLayout.titleFont)
                        .foregroundStyle(UsageTooltipPalette.textPrimary)
                        // The title names the model; a long note yields before it does.
                        .layoutPriority(1)
                    if let note {
                        Spacer(minLength: UsageTooltipLayout.px(20))
                        Text(note)
                            .font(UsageTooltipLayout.bodyFont)
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(UsageTooltipLayout.bodyFont)
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// A label on the left and a quieter value on the right — the row shape the
/// design frame uses throughout.
struct UsageTooltipSplitRow<Accessory: View>: View {
    let leading: String
    let trailing: String
    var leadingColor: Color = UsageTooltipPalette.textPrimary
    var trailingColor: Color? = nil
    /// Sits immediately before the trailing text, inside the same group, so it
    /// travels with the word instead of drifting to the middle of the row.
    @ViewBuilder var accessory: () -> Accessory
    @Environment(\.tooltipSecondaryInk) private var secondaryInk

    var body: some View {
        HStack(spacing: UsageTooltipLayout.px(20)) {
            Text(leading).foregroundStyle(leadingColor)
            Spacer(minLength: 0)
            HStack(spacing: UsageTooltipLayout.statusDotGap) {
                accessory()
                Text(trailing).foregroundStyle(trailingColor ?? secondaryInk)
            }
        }
        .font(UsageTooltipLayout.bodyFont)
        .lineLimit(1)
    }
}

extension UsageTooltipSplitRow where Accessory == EmptyView {
    init(leading: String,
         trailing: String,
         leadingColor: Color = UsageTooltipPalette.textPrimary,
         trailingColor: Color? = nil) {
        self.init(leading: leading, trailing: trailing,
                  leadingColor: leadingColor, trailingColor: trailingColor,
                  accessory: { EmptyView() })
    }
}

/// Unused rate-limit resets on this account.
private struct UsageResetCreditsSection: View {
    let credits: UsageResetCredits
    let now: Date
    @Environment(\.tooltipSecondaryInk) private var secondaryInk

    private var countText: String {
        switch credits.availableCount {
        case 0: return L10n.tr("usage.codex.no_resets")
        case 1: return L10n.tr("usage.codex.one_reset")
        case let n: return UsageTooltipCopy.format("usage.codex.reset_count", n)
        }
    }

    private var observedCountText: String {
        guard let checkedAt = credits.checkedAt else { return countText }
        return UsageTooltipCopy.format("usage.codex.reset_observed", countText, UsageTooltipCopy.age(since: checkedAt, now: now))
    }

    private var expiryText: String? {
        guard credits.availableCount > 0, let date = credits.nextExpiry, date > now else {
            return nil
        }
        let stamp = Self.stamp(for: date, now: now)
        return credits.availableCount > 1
            ? UsageTooltipCopy.format("usage.codex.next_expires", stamp)
            : UsageTooltipCopy.format("usage.codex.expires", stamp)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(UsageTooltipPalette.ringTrack)
                .frame(height: UsageTooltipLayout.hairline)
                .padding(.top, UsageTooltipLayout.codexUsageTop)

            VStack(alignment: .leading, spacing: 0) {
                Text(credits.checkedAt == nil
                     ? L10n.tr("usage.codex.resets") : L10n.tr("usage.codex.resets_cached"))
                    .font(UsageTooltipLayout.bodyFont)
                    .fontWeight(.semibold)
                    .foregroundStyle(UsageTooltipPalette.textPrimary)
                    .padding(.top, UsageTooltipLayout.blockSpacing)

                Text(observedCountText)
                    .font(UsageTooltipLayout.bodyFont)
                    .foregroundStyle(UsageTooltipPalette.textPrimary)
                    .lineLimit(1)
                    .padding(.top, UsageTooltipLayout.codexUsageRowGap)

                if let expiryText {
                    Text(expiryText)
                        .font(UsageTooltipLayout.bodyFont)
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                        .padding(.top, UsageTooltipLayout.codexUsageRowGap)
                }
            }
            .frame(height: UsageTooltipLayout.codexResetCreditsHeight, alignment: .top)
        }
    }

    /// Same date templates `UsageResetCopy` uses past the hour, so this line and
    /// the quota rows agree on what "soon" looks like.
    private static func stamp(for date: Date, now: Date, calendar: Calendar = .current) -> String {
        let formatter = UsageResetCopy.formatter(for: calendar)
        formatter.locale = Locale(identifier: L10n.locale)
        if UsageResetCopy.daysApart(from: now, to: date, calendar: calendar) >= 7 {
            formatter.setLocalizedDateFormatFromTemplate("MMM d")
        } else {
            formatter.setLocalizedDateFormatFromTemplate("E j:mm")
        }
        return formatter.string(from: date)
    }
}

/// Original LimitWindowRow's quota-only branch, including the used/left pair and pace.
private struct UsageCodexWindowRow: View {
    let window: UsageLimit
    var inset: CGFloat = 0
    let now: Date
    let settings: UsageCodexSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.tooltipSecondaryInk) private var secondaryInk

    private var trackWidth: CGFloat { UsageTooltipLayout.cardWidth - 2 * UsageTooltipLayout.cardPadding - inset }
    private var fillWidth: CGFloat {
        max(UsageTooltipLayout.barHeight, trackWidth * CGFloat(min(max(window.usedFraction ?? 0, 0), 1)))
    }
    private var barColor: Color {
        if (window.usedFraction ?? 0) >= 0.7 { return Color(red: 1, green: 63.0 / 255, blue: 0) }
        if (window.usedFraction ?? 0) >= 0.5 {
            return colorScheme == .dark ? Color(red: 242.0 / 255, green: 1, blue: 0)
                : Color(red: 176.0 / 255, green: 136.0 / 255, blue: 0)
        }
        return Color(nsColor: .controlAccentColor)
    }
    private var paceText: Text {
        guard let pace = window.usagePace(now: now) else { return Text("") }
        let text = UsageTooltipCopy.format(pace.isDeficit ? "usage.codex.deficit" : "usage.codex.reserved", pace.value)
        return Text(" · \(text)").foregroundColor(pace.isDeficit ? .orange : secondaryInk)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UsageTooltipSplitRow(leading: UsageTooltipCopy.windowTitle(window.title),
                trailing: window.resetsAt.map { UsageResetCopy.text(for: $0, now: now, format: settings.resetTimeFormat) } ?? "")
            if window.usedFraction != nil {
                ZStack(alignment: .leading) {
                    Capsule().fill(UsageTooltipPalette.barTrack)
                    Capsule().fill(barColor).frame(width: fillWidth)
                }
                .frame(width: trackWidth, height: UsageTooltipLayout.barHeight)
                .padding(.top, UsageTooltipLayout.labelToBar)
            }
            Text("\(UsageTooltipCopy.summary(window))\(paceText)")
                .font(UsageTooltipLayout.bodyFont)
                .foregroundStyle(UsageTooltipPalette.textPrimary)
                .lineLimit(1)
                .padding(.top, UsageTooltipLayout.barToUsed)
        }
    }
}

/// TooltipCard / ProviderTooltip's original Codex branches; no replacement dashboard.
struct UsageCodexTooltip: View {
    let reading: UsageReading
    let now: Date
    var direction: UsageTooltipDirection = .down
    var tailOffset: CGFloat = 0
    @Environment(\.usageTooltipSurfaceStyle) private var surfaceStyle
    @Environment(\.usageReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    private struct WindowGroup: Identifiable {
        let id: String
        let title: String?
        var windows: [UsageLimit]
    }
    private var groupedWindows: [WindowGroup] {
        var result: [WindowGroup] = []
        for window in displayReading.limits {
            if let last = result.last, last.title == window.group {
                result[result.count - 1].windows.append(window)
            } else {
                result.append(WindowGroup(id: window.group ?? window.id, title: window.group, windows: [window]))
            }
        }
        return result
    }
    private var statusMessage: String? {
        switch reading.status {
        case .disabled: return L10n.tr("usage.off_hint")
        case .notConnected: return L10n.tr("usage.\(reading.provider.rawValue).sign_in")
        case .failed, .rateLimited: return reading.detail.map(UsagePresentation.detail) ?? UsagePresentation.status(reading.status)
        case .ready, .stale: return displayReading.limits.isEmpty ? (reading.detail.map(UsagePresentation.detail) ?? L10n.tr("usage.no_reading")) : nil
        }
    }
    private var readingAge: String? {
        if reading.detail?.contains(UsageFailure.googleUnavailable.errorDescription!) == true {
            return L10n.tr("usage.google_blocked")
        }
        guard reading.status == .stale, let updated = reading.updatedAt else { return nil }
        return UsageTooltipCopy.age(since: updated, now: now)
    }
    private var settings: UsageCodexSettings { reading.codexSettings ?? UsageCodexSettings() }

    /// Match GLM's labels, but DeepSeek's session row still starts at local midnight.
    private var displayReading: UsageReading {
        guard reading.provider == .deepseek, let spend = reading.localSpend else { return reading }
        var result = reading
        func limit(_ id: String, _ title: String, _ amount: Decimal?) -> UsageLimit? {
            guard let amount, !amount.isNaN, amount >= 0 else { return nil }
            return UsageLimit(id: id, title: title, usedFraction: NSDecimalNumber(decimal: amount / 100).doubleValue)
        }
        result.limits = [
            limit("session", "Current session", spend.today.usd),
            limit("weekly", "Weekly", spend.last7Days.usd)
        ].compactMap { $0 }
        result.headlineID = "session"
        result.plan = L10n.tr("usage.spend.estimate")
        return result
    }

    var body: some View {
        let costs = UsagePresentation.calendarCosts(reading.status == .disabled ? nil : reading.calendarSpend, now: now)
        let costRowCount = (costs.today == nil ? 0 : 1) + (costs.month == nil ? 0 : 1)
        let secondaryInk = UsageTooltipGlassContrast.secondaryInk(
            surfaceStyle: surfaceStyle, colorScheme: colorScheme, reduceTransparency: reduceTransparency)
        UsageTooltipShell(height: UsageTooltipLayout.height(reading: displayReading, now: now,
                                                            statusMessage: statusMessage, costRowCount: costRowCount),
                          direction: direction, tailOffset: tailOffset) {
            VStack(alignment: .leading, spacing: 0) {
                UsageTooltipHeader(title: L10n.tr("usage.\(displayReading.provider.rawValue).title"), subtitle: displayReading.plan, note: readingAge) {
                    UsageProviderGlyph(provider: displayReading.provider)
                        .scaleEffect(UsageProviderGlyph.scale(for: displayReading.provider))
                        .frame(width: UsageNotchLayout.glyphSize, height: UsageNotchLayout.glyphSize)
                        .foregroundStyle(UsageTooltipPalette.textPrimary)
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(UsageTooltipLayout.bodyFont)
                        .foregroundStyle(UsageTooltipPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, UsageTooltipLayout.headerToBlock)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(groupedWindows.enumerated()), id: \.element.id) { groupIndex, group in
                            if let title = group.title {
                                VStack(alignment: .leading, spacing: UsageTooltipLayout.px(12)) {
                                    Text(title == "Code review" ? L10n.tr("usage.codex.code_review") : title)
                                        .font(UsageTooltipLayout.bodyFont).fontWeight(.semibold)
                                        .foregroundStyle(UsageTooltipPalette.textPrimary)
                                        .padding(.leading, UsageTooltipLayout.px(4))
                                    VStack(alignment: .leading, spacing: UsageTooltipLayout.blockSpacing) {
                                        ForEach(Array(group.windows.enumerated()), id: \.element.id) { index, window in
                                            UsageCodexWindowRow(window: window, inset: 2 * UsageTooltipLayout.px(16), now: now, settings: settings)
                                                .padding(.top, index == 0 ? 0 : UsageTooltipLayout.blockSpacing)
                                        }
                                    }
                                    .padding(UsageTooltipLayout.px(16))
                                    .overlay(RoundedRectangle(cornerRadius: UsageTooltipLayout.px(20))
                                        .stroke(Color.white.opacity(0.25), lineWidth: UsageTooltipLayout.px(1.5)))
                                }
                                .padding(.top, groupIndex == 0 ? UsageTooltipLayout.headerToBlock : UsageTooltipLayout.px(28))
                            } else {
                                ForEach(Array(group.windows.enumerated()), id: \.element.id) { index, window in
                                    UsageCodexWindowRow(window: window, now: now, settings: settings)
                                        .padding(.top, groupIndex == 0 && index == 0 ? UsageTooltipLayout.headerToBlock : UsageTooltipLayout.blockSpacing)
                                }
                            }
                        }
                    }
                    .padding(.bottom, groupedWindows.contains { $0.title != nil } ? UsageTooltipLayout.px(8) : 0)
                }
                if let credits = reading.resetCredits?.unexpired(at: now), credits.availableCount > 0 {
                    UsageResetCreditsSection(credits: credits, now: now)
                }
                if costRowCount > 0 {
                    Rectangle()
                        .fill(UsageTooltipPalette.ringTrack)
                        .frame(height: UsageTooltipLayout.hairline)
                        .padding(.top, UsageTooltipLayout.codexUsageTop)
                    if let todayCost = costs.today {
                        UsageTooltipSplitRow(leading: L10n.tr("usage.pi_cost.today"), trailing: todayCost, leadingColor: secondaryInk)
                            .padding(.top, UsageTooltipLayout.blockSpacing)
                    }
                    if let monthCost = costs.month {
                        UsageTooltipSplitRow(leading: L10n.tr("usage.pi_cost.month"), trailing: monthCost, leadingColor: secondaryInk)
                            .padding(.top, costs.today == nil ? UsageTooltipLayout.blockSpacing : UsageTooltipLayout.codexUsageRowGap)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .id(displayReading.id + "-" + L10n.locale)
        }
        .environment(\.tooltipSecondaryInk, secondaryInk)
    }
}
