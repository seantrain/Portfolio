import SwiftUI
import WidgetKit

private struct PortfolioOverviewEntry: TimelineEntry {
    let date: Date
    let totalValue: Double
    let dailyChange: Double?
    let dailyChangePercent: Double?
    let lastUpdated: Date?
    let isAppLockEnabled: Bool
}

private struct PortfolioOverviewProvider: TimelineProvider {
    func placeholder(in context: Context) -> PortfolioOverviewEntry {
        PortfolioOverviewEntry(date: .now, totalValue: 250_000, dailyChange: 1_250,
                               dailyChangePercent: 0.5, lastUpdated: .now, isAppLockEnabled: false)
    }
    func getSnapshot(in context: Context, completion: @escaping (PortfolioOverviewEntry) -> Void) {
        completion(makeEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PortfolioOverviewEntry>) -> Void) {
        completion(Timeline(entries: [makeEntry()], policy: .after(Date.now.addingTimeInterval(30 * 60))))
    }
    private func makeEntry() -> PortfolioOverviewEntry {
        let stored = PortfolioWidgetDataStore.load()
        return PortfolioOverviewEntry(date: .now, totalValue: stored.totalValue,
                                      dailyChange: stored.dailyChange,
                                      dailyChangePercent: stored.dailyChangePercent,
                                      lastUpdated: stored.updatedAt,
                                      isAppLockEnabled: stored.isAppLockEnabled)
    }
}

private struct PortfolioOverviewWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PortfolioOverviewEntry
    var body: some View {
        if family == .systemSmall {
            smallWidget
        } else {
            mediumWidget
        }
    }

    private var smallWidget: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "chart.pie.fill").foregroundStyle(.tint)
                Text("PORTFOLIO").font(.caption2.weight(.bold)).tracking(0.7).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if entry.isAppLockEnabled {
                Text("Values hidden").font(.headline).lineLimit(2)
            } else {
                Text(entry.totalValue, format: .currency(code: "GBP").precision(.fractionLength(0)))
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1)
            }
            if entry.isAppLockEnabled {
                Text("Open app to view").font(.caption2).foregroundStyle(.secondary)
            } else if let change = entry.dailyChange, let percent = entry.dailyChangePercent {
                VStack(alignment: .leading, spacing: 2) {
                    Text(change, format: .currency(code: "GBP").sign(strategy: .always()).precision(.fractionLength(0)))
                    Text("\(percent, format: .number.precision(.fractionLength(1)))% today")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(change >= 0 ? .green : .red)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            } else {
                Text("Daily change available after 24 hours").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            if let updated = entry.lastUpdated {
                Text("Updated \(updated, style: .time)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding()
        .containerBackground(.background, for: .widget)
    }

    private var mediumWidget: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "chart.pie.fill").foregroundStyle(.tint)
                Text("PORTFOLIO").font(.caption.weight(.bold)).tracking(1).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if entry.isAppLockEnabled {
                Text("Open Portfolio to view values")
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            } else {
                Text(entry.totalValue, format: .currency(code: "GBP").precision(.fractionLength(0)))
                    .font(.system(size: 29, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.65).lineLimit(1)
            }
            if entry.isAppLockEnabled {
                Text("Values hidden while app lock is enabled")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let change = entry.dailyChange, let percent = entry.dailyChangePercent {
                HStack(spacing: 5) {
                    Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                    Text(change, format: .currency(code: "GBP").sign(strategy: .always()))
                    Text("(\(percent, format: .number.precision(.fractionLength(2)))%)")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(change >= 0 ? .green : .red)
            } else {
                Text("Daily change building — available after 24 hours")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack {
                Text("Daily change")
                Spacer()
                if let updated = entry.lastUpdated { Text(updated, style: .time) }
                else { Text("Open app to update") }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding()
        .containerBackground(.background, for: .widget)
    }
}

@main
struct PortfolioWidgetExtension: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PortfolioOverviewWidget", provider: PortfolioOverviewProvider()) { entry in
            PortfolioOverviewWidgetView(entry: entry)
        }
        .configurationDisplayName("Portfolio Overview")
        .description("Your total portfolio value and daily change in pounds and percent.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
