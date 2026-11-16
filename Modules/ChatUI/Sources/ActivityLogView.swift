import Localization
import SwiftUI

@MainActor
public struct ActivityLogView: View {
    @State private var activityLogViewModel: ActivityLogViewModel

    /// Icon + tint per event source; raw source string doubles as the l10n key suffix.
    private static let sourceStyles: [String: (symbol: String, tint: Color)] = [
        "appActivated": ("house.fill", .blue),
        "appDeactivated": ("arrow.uturn.left", .blue),
        "clipboardChanged": ("doc.on.doc", .teal),
        "custom": ("sparkles", .purple),
        "fileChanged": ("folder.badge.gearshape", .brown),
        "moodChange": ("heart.fill", .pink),
        "petBehavior": ("pawprint", .orange),
        "petClick": ("hand.tap.fill", .green),
        "petInteraction": ("person.2.fill", .indigo),
        "timerFired": ("timer", .secondary),
        "gamePlay": ("gamecontroller", .green),
    ]
    private static let fallbackStyle = (symbol: "gearshape", tint: Color.secondary)

    public init(
        activityLogViewModel: ActivityLogViewModel = ActivityLogViewModel(loadEvents: { _, _ in [] })
    ) {
        _activityLogViewModel = State(initialValue: activityLogViewModel)
    }

    public var body: some View {
        List {
            if let errorMessage = activityLogViewModel.errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .padding(.vertical, 6)
                }
            }

            Section(L10n.activityLogRecent) {
                if activityLogViewModel.events.isEmpty, !activityLogViewModel.isLoading {
                    ContentUnavailableView(
                        L10n.activityLogEmpty,
                        systemImage: "clock.arrow.circlepath",
                        description: Text(L10n.tr("activity.empty_hint"))
                    )
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
                } else {
                    ForEach(activityLogViewModel.events) { entry in
                        row(entry)
                    }

                    if activityLogViewModel.isLoading {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    } else if activityLogViewModel.canLoadMore {
                        Button(L10n.activityLogLoadMore) {
                            Task { await activityLogViewModel.loadMore() }
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
        }
        .listStyle(.inset)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(L10n.activityLogTitle)
        .frame(minWidth: 480, minHeight: 420)
        .task {
            if activityLogViewModel.events.isEmpty {
                await activityLogViewModel.refresh()
            }
        }
    }

    private func row(_ entry: ActivityLogViewModel.EventEntry) -> some View {
        let style = Self.sourceStyles[entry.source] ?? Self.fallbackStyle
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: style.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(style.tint)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(style.tint.opacity(0.13)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.localizedSource(entry.source))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Spacer(minLength: 8)
                    Text(entry.timestamp, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(entry.timestamp.formatted(date: .long, time: .standard))
                }
                Text(entry.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
            }
            .padding(.vertical, 2)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private static func localizedSource(_ source: String) -> String {
        let key = "activity.source.\(source)"
        let localized = L10n.tr(key)
        return localized == key ? source : localized
    }
}
