import Charts
import Localization
import SwiftUI

@MainActor
public struct StatisticsView: View {
    @State private var statisticsViewModel: StatisticsViewModel

    private struct DailyInteractionChartItem: Identifiable {
        let id = UUID()
        let date: String
        let category: String
        let count: Int
    }

    public init(
        statisticsViewModel: StatisticsViewModel = StatisticsViewModel()
    ) {
        _statisticsViewModel = State(initialValue: statisticsViewModel)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker(L10n.tr("stats.range.label"), selection: $statisticsViewModel.selectedDays) {
                Text(L10n.tr("stats.range.7")).tag(7)
                Text(L10n.tr("stats.range.30")).tag(30)
            }
            .pickerStyle(.segmented)
            .frame(width: 240)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    moodSection
                    behaviorSection
                    interactionSection
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
                .overlay {
                    if statisticsViewModel.isLoading {
                        ProgressView()
                            .controlSize(.large)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .padding(24)
        .frame(minWidth: 580, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(L10n.menuStatistics)
        .task {
            await statisticsViewModel.refresh()
        }
        .onChange(of: statisticsViewModel.selectedDays) { _, _ in
            Task {
                await statisticsViewModel.refresh()
            }
        }
    }

    // MARK: Sections

    private var moodSection: some View {
        sectionCard("stats.mood.title", subtitleKey: "stats.mood.subtitle", systemImage: "heart.text.square") {
            if statisticsViewModel.moodHistory.isEmpty {
                emptyPlaceholder(L10n.tr("stats.mood.empty"))
            } else {
                Chart {
                    ForEach(statisticsViewModel.moodHistory) { point in
                        LineMark(
                            x: .value(L10n.tr("stats.mood.title"), point.timestamp),
                            y: .value(L10n.tr("stats.axis.mood"), point.happiness)
                        )
                        .foregroundStyle(by: .value(L10n.tr("home.pet"), point.petName))
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                }
                .chartYScale(domain: 0 ... 100)
                .chartYAxisLabel(L10n.tr("stats.axis.mood"))
                .chartXAxis {
                    AxisMarks(values: .automatic) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month().day().hour())
                    }
                }
                .frame(height: 220)
            }
        }
    }

    private var behaviorSection: some View {
        sectionCard("stats.behavior.title", subtitleKey: "stats.behavior.subtitle", systemImage: "pawprint") {
            if statisticsViewModel.behaviorCounts.isEmpty {
                emptyPlaceholder(L10n.tr("stats.behavior.empty"))
            } else {
                Chart {
                    ForEach(statisticsViewModel.behaviorCounts) { item in
                        BarMark(
                            x: .value(L10n.tr("stats.behavior.title"), Self.localizedBehavior(item.state)),
                            y: .value(L10n.tr("stats.axis.count"), item.count)
                        )
                        .foregroundStyle(by: .value(L10n.tr("home.pet"), item.petName))
                        .cornerRadius(4)
                        .annotation(position: .top, alignment: .center) {
                            Text(Self.countLabel(item.count))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .chartYAxisLabel(L10n.tr("stats.axis.count"))
                .chartXAxis {
                    AxisMarks { _ in
                        AxisValueLabel()
                            .font(.caption2)
                    }
                }
                .frame(height: 240)
            }
        }
    }

    private var interactionSection: some View {
        sectionCard("stats.interaction.title", subtitleKey: "stats.interaction.subtitle", systemImage: "calendar.day.timeline.left") {
            if statisticsViewModel.dailyInteractions.isEmpty {
                emptyPlaceholder(L10n.tr("stats.interaction.empty"))
            } else {
                Chart {
                    ForEach(dailyInteractionChartItems) { item in
                        BarMark(
                            x: .value(L10n.tr("stats.interaction.title"), Self.shortDate(item.date)),
                            y: .value(L10n.tr("stats.axis.count"), item.count)
                        )
                        .foregroundStyle(by: .value(L10n.tr("stats.series.autonomous"), item.category))
                        .cornerRadius(3)
                    }
                }
                .chartForegroundStyleScale([
                    L10n.tr("stats.series.clicks"): Color.blue,
                    L10n.tr("stats.series.games"): Color.purple,
                    L10n.tr("stats.series.autonomous"): Color.teal,
                ])
                .chartYAxisLabel(L10n.tr("stats.axis.count"))
                .frame(height: 220)
            }
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private func sectionCard<Content: View>(
        _ titleKey: String,
        subtitleKey: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.tr(titleKey), systemImage: systemImage)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            Text(L10n.tr(subtitleKey))
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }

    @ViewBuilder
    private func emptyPlaceholder(_ text: String) -> some View {
        HStack {
            Spacer()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 40)
            Spacer()
        }
    }

    /// "2026-03-29" → "03/29"
    private static func shortDate(_ dateString: String) -> String {
        let parts = dateString.split(separator: "-")
        guard parts.count == 3 else { return dateString }
        return "\(parts[1])/\(parts[2])"
    }

    private static func countLabel(_ count: Int) -> String {
        count >= 1_000_000 ? String(format: "%.1fM", Double(count) / 1_000_000)
            : count >= 1_000 ? String(format: "%.1fk", Double(count) / 1_000)
            : "\(count)"
    }

    private static func localizedBehavior(_ state: String) -> String {
        state == StatisticsViewModel.otherBehaviorState
            ? L10n.tr("stats.behavior.other")
            : L10n.tr("stats.behavior.\(state)")
    }

    private var dailyInteractionChartItems: [DailyInteractionChartItem] {
        statisticsViewModel.dailyInteractions.flatMap { item in
            [
                DailyInteractionChartItem(date: item.date, category: L10n.tr("stats.series.clicks"), count: item.clicks),
                DailyInteractionChartItem(date: item.date, category: L10n.tr("stats.series.games"), count: item.games),
                DailyInteractionChartItem(date: item.date, category: L10n.tr("stats.series.autonomous"), count: item.interactions),
            ]
            .filter { $0.count > 0 }
        }
    }
}
