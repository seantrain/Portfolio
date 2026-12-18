import SwiftUI
import SwiftData
import Charts
import LocalAuthentication
import UserNotifications
import UniformTypeIdentifiers



private struct PortfolioNumbersHiddenKey: EnvironmentKey {
    static let defaultValue = false
}
private struct PortfolioSectionAccentKey: EnvironmentKey {
    static let defaultValue = Color(red: 0.94, green: 0.76, blue: 0.40)
}

private extension EnvironmentValues {
    var portfolioNumbersHidden: Bool {
        get { self[PortfolioNumbersHiddenKey.self] }
        set { self[PortfolioNumbersHiddenKey.self] = newValue }
    }
    var portfolioSectionAccent: Color {
        get { self[PortfolioSectionAccentKey.self] }
        set { self[PortfolioSectionAccentKey.self] = newValue }
    }
}

private struct PrivacyText: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let value: String

    var body: some View {
        Text(numbersHidden ? "••••••••" : value)
    }
}

private enum PortfolioDesign {
    static let background = Color.black
    static let surface = Color.white.opacity(0.045)
    static let elevatedSurface = Color.white.opacity(0.065)
    static let outline = Color.white.opacity(0.12)
    static let gold = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .light
            ? UIColor(red: 0.62, green: 0.40, blue: 0.12, alpha: 1)
            : UIColor(red: 0.94, green: 0.76, blue: 0.40, alpha: 1)
    })
}

private struct PortfolioAtmosphere: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            colorScheme == .light ? Color(uiColor: .systemBackground) : PortfolioDesign.background
            RadialGradient(
                colors: [
                    Color(red: 0.06, green: 0.34, blue: 0.20).opacity(colorScheme == .light ? 0.08 : 0.34),
                    .clear
                ],
                center: .topLeading, startRadius: 20, endRadius: 520
            )
            RadialGradient(
                colors: [
                    (colorScheme == .light ? Color(red: 0.62, green: 0.40, blue: 0.12) : PortfolioDesign.gold)
                        .opacity(colorScheme == .light ? 0.06 : 0.10),
                    .clear
                ],
                center: .bottomTrailing, startRadius: 10, endRadius: 430
            )
        }
    }
}

private struct PortfolioGlassModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .glassEffect(.regular, in: shape)
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.075), Color.white.opacity(0.012), Color.clear],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
                // Decorative glass highlights must never sit in the hit-testing path.
                .allowsHitTesting(false)
            }
            .overlay {
                shape.stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), Color.white.opacity(0.055), Color.white.opacity(0.12)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
            }
    }
}

private extension View {
    func portfolioGlass(cornerRadius: CGFloat = 22) -> some View {
        modifier(PortfolioGlassModifier(cornerRadius: cornerRadius))
    }
}

private enum PortfolioNotificationScheduler {
    static let updateID = "portfolio-update-reminder"
    static func requestPermission() async -> Bool {
        do { return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) }
        catch { return false }
    }
    static func scheduleUpdateReminder(frequency: String, weekday: Int, dayOfMonth: Int, hour: Int, minute: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [updateID])
        var components = DateComponents()
        components.hour = hour; components.minute = minute
        if frequency == "Weekly" { components.weekday = weekday }
        if frequency == "Monthly" { components.day = dayOfMonth }
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let content = UNMutableNotificationContent()
        content.title = "Portfolio check-in"
        content.body = "Take a moment to update your portfolio values."
        content.sound = .default
        center.add(UNNotificationRequest(identifier: updateID, content: content, trigger: trigger))
    }
    static func schedulePromotionalRateReminders(accounts: [CashAccount]) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let oldIDs = requests.map(\.identifier).filter { $0.hasPrefix("portfolio-promo-rate-") }
            center.removePendingNotificationRequests(withIdentifiers: oldIDs)
            let calendar = Calendar.current
            for account in accounts where account.isDebt && (account.isPromotionalRate ?? false) && (account.promotionalRateReminderEnabled ?? false) {
                guard let expiry = account.promotionalRateExpiryDate,
                      let reminderDate = calendar.date(byAdding: .month, value: -1, to: calendar.startOfDay(for: expiry)),
                      let fireDate = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: reminderDate),
                      fireDate > .now else { continue }
                let content = UNMutableNotificationContent()
                content.title = "Promotional debt rate ending soon"
                content.body = "The promotional interest rate on \(account.name) expires on \(expiry.formatted(date: .long, time: .omitted))."
                content.sound = .default
                let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                center.add(UNNotificationRequest(identifier: "portfolio-promo-rate-\(account.persistentModelID.hashValue)", content: content, trigger: trigger))
            }
        }
    }
    static func scheduleMaturityReminders(accounts: [CashAccount], dayBefore: Bool, onDay: Bool) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let oldIDs = requests.map(\.identifier).filter { $0.hasPrefix("portfolio-maturity-") }
            center.removePendingNotificationRequests(withIdentifiers: oldIDs)
            guard dayBefore || onDay else { return }
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: .now)
            for account in accounts where !account.isDebt {
                guard let maturity = account.maturityDate else { continue }
                let accountKey = String(account.persistentModelID.hashValue)
                for (suffix, offset, enabled) in [("before", -1, dayBefore), ("day", 0, onDay)] where enabled {
                    guard let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: maturity)),
                          date >= today,
                          let fireDate = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date),
                          fireDate > .now else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = offset == -1 ? "Savings mature tomorrow" : "Savings mature today"
                    content.body = "\(account.name) is due to mature on \(maturity.formatted(date: .long, time: .omitted))."
                    content.sound = .default
                    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                    center.add(UNNotificationRequest(identifier: "portfolio-maturity-\(accountKey)-\(suffix)", content: content, trigger: trigger))
                }
            }
        }
    }
}

private func currentISATaxYearStartYear(for date: Date = .now) -> Int {
    let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
    let year = parts.year ?? 2026
    return (parts.month ?? 1) > 4 || ((parts.month ?? 1) == 4 && (parts.day ?? 1) >= 6) ? year : year - 1
}

private enum PortfolioTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case stocks = "Stocks"
    case stocksISA = "ISAs"
    case cash = "Cash"
    case crypto = "Crypto"
    case property = "Property"
    case pension = "Pension"
    case financialIndependence = "Financial Independence"
    var id: String { rawValue }
    static let defaultOrder = ["Overview", "Stocks", "ISAs", "Cash", "Crypto", "Property"]
    var accentColor: Color {
        switch self {
        case .overview, .property: return PortfolioDesign.gold
        case .stocks: return Color(red: 0.30, green: 0.72, blue: 0.95)
        case .stocksISA: return Color(red: 0.12, green: 0.94, blue: 0.48)
        case .cash: return Color(red: 0.12, green: 0.94, blue: 0.48)
        case .crypto: return Color(red: 0.95, green: 0.62, blue: 0.28)
        case .pension: return Color.cyan
        case .financialIndependence: return PortfolioDesign.gold
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "chart.pie.fill"
        case .stocks: return "chart.line.uptrend.xyaxis"
        case .stocksISA: return "building.columns"
        case .cash: return "banknote"
        case .crypto: return "bitcoinsign.circle"
        case .property: return "house"
        case .pension: return "banknote"
        case .financialIndependence: return "target"
        }
    }
}
private enum HoldingSort: String, CaseIterable, Identifiable {
    case name = "Name"
    case value = "Total value"
    case percentageGain = "Percentage gain"
    case profit = "Total profit"
    var id: String { rawValue }
}
private enum CashSort: String, CaseIterable, Identifiable {
    case name = "Name", value = "Total value", interestRate = "Interest rate"
    var id: String { rawValue }
}
private enum CashFolderSort: String, CaseIterable, Identifiable {
    case name = "Name", value = "Total value", interestRate = "Interest rate"
    var id: String { rawValue }
}
private enum PropertySort: String, CaseIterable, Identifiable {
    case name = "Name", value = "Total value"
    var id: String { rawValue }
}
private enum HistoryRange: String, CaseIterable, Identifiable {
    case day = "1D", week = "1W", month = "1M", threeMonths = "3M", yearToDate = "YTD", year = "1Y", all = "All"
    var id: String { rawValue }
    func startDate(from now: Date) -> Date? {
        let calendar = Calendar.current
        switch self {
        case .day: return calendar.date(byAdding: .day, value: -1, to: now)
        case .week: return calendar.date(byAdding: .day, value: -7, to: now)
        case .month: return calendar.date(byAdding: .month, value: -1, to: now)
        case .threeMonths: return calendar.date(byAdding: .month, value: -3, to: now)
        case .year: return calendar.date(byAdding: .year, value: -1, to: now)
        case .yearToDate: return calendar.date(from: calendar.dateComponents([.year], from: now))
        case .all: return nil
        }
    }
}
private struct PortfolioDailyChange {
    let amount: Double
    let percentage: Double
}

private func portfolioDailyChange(
    snapshots: [PortfolioSnapshot],
    currentValue: Double,
    historicalValue: (PortfolioSnapshot) -> Double?
) -> PortfolioDailyChange? {
    let cutoff = Date.now.addingTimeInterval(-23 * 60 * 60)
    guard let baseline = snapshots.last(where: { $0.capturedAt <= cutoff }),
          let previousValue = historicalValue(baseline),
          previousValue > 0 else { return nil }
    let amount = currentValue - previousValue
    return PortfolioDailyChange(amount: amount, percentage: amount / previousValue * 100)
}

private struct DailyChangeSummary: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let change: PortfolioDailyChange?

    var body: some View {
        if let change {
            if numbersHidden {
                Text("•••••••• · 24h")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("24 hour change hidden")
            } else {
                let sign = change.amount >= 0 ? "+" : "−"
                let amount = abs(change.amount).formatted(.currency(code: "GBP"))
                Text("\(sign)\(amount) (\(String(format: "%+.2f%%", change.percentage))) · 24h")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(change.amount > 0 ? Color.green : (change.amount < 0 ? Color.red : Color.secondary))
                    .accessibilityLabel("24 hour change")
            }
        }
    }
}

private struct PortfolioHistoryPoint: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}
private struct PortfolioHistorySeries: Identifiable {
    let name: String
    let color: Color
    let points: [PortfolioHistoryPoint]
    var id: String { name }
}
private enum PortfolioBenchmark: String, CaseIterable, Identifiable, Hashable {
    case sp500 = "S&P 500"
    case ftseAllWorld = "FTSE All-World"
    case nasdaq100 = "Nasdaq-100"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .sp500: return "VUAG.L"
        case .ftseAllWorld: return "VWRP.L"
        case .nasdaq100: return "EQQQ.L"
        }
    }
    var color: Color {
        switch self {
        case .sp500: return Color(red: 0.25, green: 0.72, blue: 1.0)
        case .ftseAllWorld: return Color(red: 0.95, green: 0.68, blue: 0.28)
        case .nasdaq100: return Color(red: 0.78, green: 0.48, blue: 0.95)
        }
    }
}

private struct PortfolioBenchmarkService {
    static func history(for benchmark: PortfolioBenchmark, from start: Date, to end: Date) async throws -> [PortfolioHistoryPoint] {
        let interval = end.timeIntervalSince(start)
        let intervalName = interval <= 2 * 24 * 60 * 60 ? "5m" : (interval <= 8 * 24 * 60 * 60 ? "30m" : "1d")
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(benchmark.symbol)")
        components?.queryItems = [
            URLQueryItem(name: "period1", value: String(Int(start.timeIntervalSince1970))),
            URLQueryItem(name: "period2", value: String(Int(end.timeIntervalSince1970))),
            URLQueryItem(name: "interval", value: intervalName),
            URLQueryItem(name: "events", value: "div,splits")
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("Mozilla/5.0 Portfolio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = root["chart"] as? [String: Any],
              let result = (chart["result"] as? [[String: Any]])?.first,
              let timestamps = result["timestamp"] as? [NSNumber],
              let indicators = result["indicators"] as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }

        let adjusted = (indicators["adjclose"] as? [[String: Any]])?.first?["adjclose"] as? [Any]
        let closes = (indicators["quote"] as? [[String: Any]])?.first?["close"] as? [Any]
        let prices = adjusted ?? closes
        guard let prices else { throw URLError(.cannotParseResponse) }

        return timestamps.indices.compactMap { index in
            guard index < prices.count,
                  let price = prices[index] as? NSNumber,
                  price.doubleValue > 0 else { return nil }
            return PortfolioHistoryPoint(date: Date(timeIntervalSince1970: timestamps[index].doubleValue),
                                         value: price.doubleValue)
        }.sorted { $0.date < $1.date }
    }
}

private struct PortfolioBenchmarkSeries: Identifiable {
    let benchmark: PortfolioBenchmark
    let points: [PortfolioHistoryPoint]
    var id: PortfolioBenchmark { benchmark }
}

private struct PortfolioHistoryChart: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    @Environment(\.portfolioSectionAccent) private var sectionAccent
    let title: String
    let points: [PortfolioHistoryPoint]
    var benchmarksEnabled: Bool = false
    @State private var selectedRange: HistoryRange = .all
    @State private var selectedDate: Date?
    @State private var enabledBenchmarks: Set<PortfolioBenchmark> = []
    @State private var benchmarkSeries: [PortfolioBenchmark: [PortfolioHistoryPoint]] = [:]
    @State private var isLoadingBenchmarks = false
    @State private var benchmarkError: String?

    private var visiblePoints: [PortfolioHistoryPoint] {
        guard let start = selectedRange.startDate(from: .now) else { return points }
        return points.filter { $0.date >= start }
    }
    private var visibleBenchmarks: [PortfolioBenchmarkSeries] {
        PortfolioBenchmark.allCases.compactMap { benchmark in
            guard enabledBenchmarks.contains(benchmark), let values = benchmarkSeries[benchmark], !values.isEmpty else { return nil }
            return PortfolioBenchmarkSeries(benchmark: benchmark, points: values)
        }
    }
    private var selectedPoint: PortfolioHistoryPoint? {
        guard let selectedDate else { return nil }
        return visiblePoints.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }
    private var yDomain: ClosedRange<Double> {
        let values = visiblePoints.map(\.value) + visibleBenchmarks.flatMap { $0.points.map(\.value) }
        guard let minimum = values.min(), let maximum = values.max() else { return 0...1 }
        let padding = max(max((maximum - minimum) * 0.12, abs(maximum) * 0.001), 1)
        return (minimum - padding)...(maximum + padding)
    }
    private var benchmarkRequestKey: String {
        selectedRange.rawValue + "|" + enabledBenchmarks.map(\.rawValue).sorted().joined(separator: ",")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(HistoryRange.allCases) { range in
                        Button {
                            selectedRange = range
                            selectedDate = nil
                        } label: {
                            Text(range.rawValue).font(.caption.weight(.semibold))
                                .padding(.horizontal, 11).padding(.vertical, 7)
                                .foregroundStyle(selectedRange == range ? Color.white : Color.primary)
                                .background(selectedRange == range ? sectionAccent : Color.white.opacity(0.08), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
            if benchmarksEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        ForEach(PortfolioBenchmark.allCases) { benchmark in
                            let isSelected = enabledBenchmarks.contains(benchmark)
                            Button {
                                if isSelected { enabledBenchmarks.remove(benchmark) }
                                else { enabledBenchmarks.insert(benchmark) }
                            } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(isSelected ? benchmark.color : Color.secondary.opacity(0.45)).frame(width: 7, height: 7)
                                    Text(benchmark == .nasdaq100 ? "Nasdaq" : (benchmark == .ftseAllWorld ? "FTSE All-World" : "S&P 500"))
                                        .font(.caption2.weight(.semibold))
                                }
                                .padding(.horizontal, 9).padding(.vertical, 7)
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                .background(isSelected ? benchmark.color.opacity(0.14) : Color.white.opacity(0.055), in: Capsule())
                                .overlay(Capsule().stroke(isSelected ? benchmark.color.opacity(0.5) : Color.clear, lineWidth: 1))
                            }.buttonStyle(.plain)
                        }
                        if isLoadingBenchmarks { ProgressView().controlSize(.mini) }
                    }
                    if let benchmarkError {
                        Text(benchmarkError).font(.caption2).foregroundStyle(.secondary)
                    } else if !enabledBenchmarks.isEmpty {
                        Text("GBP-listed ETF proxies; adjusted prices include distributions. Each line is rebased to the portfolio value at the start of this period.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if visiblePoints.count > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    if let point = selectedPoint {
                        HStack(alignment: .firstTextBaseline) {
                            Text(point.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            PrivacyText(value: point.value.formatted(.currency(code: "GBP"))).font(.headline.weight(.semibold)).monospacedDigit()
                        }
                    } else {
                        Text("Touch and hold, then drag along the graph to inspect values.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Chart {
                    ForEach(visiblePoints) { point in
                        AreaMark(x: .value("Date", point.date), yStart: .value("Chart baseline", yDomain.lowerBound), yEnd: .value("Value", point.value))
                            .foregroundStyle(sectionAccent.opacity(0.13))
                        LineMark(x: .value("Date", point.date), y: .value("Value", point.value), series: .value("Series", "Portfolio"))
                            .foregroundStyle(sectionAccent).lineStyle(StrokeStyle(lineWidth: 2.5))
                    }
                    ForEach(visibleBenchmarks) { series in
                        ForEach(series.points) { point in
                            LineMark(x: .value("Date", point.date), y: .value("Value", point.value), series: .value("Series", series.benchmark.rawValue))
                                .foregroundStyle(series.benchmark.color)
                                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        }
                    }
                    if let selectedDate {
                        RuleMark(x: .value("Selected date", selectedDate)).foregroundStyle(Color.secondary.opacity(0.65))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    if let point = selectedPoint {
                        PointMark(x: .value("Selected date", point.date), y: .value("Selected value", point.value))
                            .foregroundStyle(sectionAccent).symbolSize(65)
                    }
                }
                .chartXSelection(value: $selectedDate)
                .chartYScale(domain: yDomain)
                .chartYAxis {
                    AxisMarks(position: .leading) {
                        if numbersHidden {
                            AxisValueLabel { Text("****") }
                        } else {
                            AxisValueLabel(format: .currency(code: "GBP").precision(.fractionLength(0)))
                        }
                    }
                }
                .frame(height: 190)
            } else {
                Text(visiblePoints.isEmpty ? "No snapshots in this period." : "History will appear as snapshots are recorded.")
                    .font(.subheadline).foregroundStyle(.secondary).frame(height: 190, alignment: .center)
            }
        }
        .padding(17)
        .portfolioGlass(cornerRadius: 22)
        .task(id: benchmarkRequestKey) { await loadBenchmarks() }
    }

    @MainActor
    private func loadBenchmarks() async {
        guard benchmarksEnabled, !enabledBenchmarks.isEmpty else {
            isLoadingBenchmarks = false
            benchmarkError = nil
            return
        }
        guard let firstPortfolioPoint = visiblePoints.first, visiblePoints.count > 1 else {
            benchmarkError = "Add more portfolio snapshots to compare benchmark performance."
            return
        }
        let start = firstPortfolioPoint.date
        let end = visiblePoints.last?.date ?? Date.now
        isLoadingBenchmarks = true
        benchmarkError = nil
        defer { isLoadingBenchmarks = false }

        for benchmark in PortfolioBenchmark.allCases where enabledBenchmarks.contains(benchmark) {
            do {
                let rawPoints = try await PortfolioBenchmarkService.history(for: benchmark, from: start, to: end)
                guard let firstPrice = rawPoints.first?.value, firstPrice > 0 else {
                    benchmarkSeries[benchmark] = nil
                    continue
                }
                let baselineValue = firstPortfolioPoint.value
                benchmarkSeries[benchmark] = rawPoints.map {
                    PortfolioHistoryPoint(date: $0.date, value: baselineValue * ($0.value / firstPrice))
                }
            } catch {
                benchmarkSeries[benchmark] = nil
                benchmarkError = "Some benchmark data could not be loaded. Tap the benchmark again to retry."
            }
        }
    }
}

@Model
final class CashAccount {
    var name: String
    var balance: Double
    var accountType: String = "Accessible savings"
    var interestRate: Double?
    var maturityDate: Date?
    var interestCalculation: String? = nil
    var interestPaymentDate: Date? = nil
    var monthlyDeposit: Double? = nil
    var openedDate: Date? = nil
    var numberOfDeposits: Int? = nil
    var isaAllowanceAllocated: Double? = nil
    var isaAllowanceTaxYear: Int? = nil
    var isPromotionalRate: Bool? = false
    var promotionalRateExpiryDate: Date? = nil
    var promotionalRateReminderEnabled: Bool? = false
    var isClosed: Bool = false
    var archivedTaxYear: Int? = nil
    var updatedAt: Date
    var isDebt: Bool { ["Credit card", "Loan", "Overdraft"].contains(accountType) }
    var netBalance: Double { isDebt ? -abs(balance) : balance }

    init(name: String, balance: Double, accountType: String = "Accessible savings",
         interestRate: Double? = nil, maturityDate: Date? = nil) {
        self.name = name
        self.balance = balance
        self.accountType = accountType
        self.interestRate = interestRate
        self.maturityDate = maturityDate
        self.updatedAt = .now
    }
}

@Model
final class CashInterestPayment {
    var date: Date
    var amount: Double
    var notes: String = ""
    var accountName: String? = nil
    var sectionKey: String? = nil
    var transferredOut: Bool = false
    init(date: Date = .now, amount: Double, notes: String = "", accountName: String? = nil, sectionKey: String? = nil, transferredOut: Bool = false) {
        self.date = date
        self.amount = amount
        self.notes = notes
        self.accountName = accountName
        self.sectionKey = sectionKey
        self.transferredOut = transferredOut
    }
}

@Model
final class PremiumBondPrize {
    var accountName: String
    var month: Date
    var expectedPrize: Double
    var actualPrize: Double
    var reinvested: Bool? = nil
    var recordedAt: Date
    init(accountName: String, month: Date, expectedPrize: Double, actualPrize: Double, reinvested: Bool = false) {
        self.accountName = accountName
        self.month = month
        self.expectedPrize = expectedPrize
        self.actualPrize = actualPrize
        self.reinvested = reinvested
        self.recordedAt = .now
    }
}

@Model
final class DividendPayment {
    var holdingSymbol: String
    var holdingName: String
    var accountType: String
    var paymentDate: Date
    var amount: Double
    var notes: String
    var externalID: String? = nil
    var importSource: String? = nil
    init(holdingSymbol: String, holdingName: String, accountType: String, paymentDate: Date = .now, amount: Double, notes: String = "", externalID: String? = nil, importSource: String? = nil) {
        self.holdingSymbol = holdingSymbol
        self.holdingName = holdingName
        self.accountType = accountType
        self.paymentDate = paymentDate
        self.amount = amount
        self.notes = notes
        self.externalID = externalID
        self.importSource = importSource
    }
}

@Model
final class PensionBalance {
    var name: String = "Pension"
    var totalValue: Double
    var updatedAt: Date
    init(name: String = "Pension", totalValue: Double) {
        self.name = name
        self.totalValue = totalValue
        self.updatedAt = .now
    }
}

@Model
final class PropertyAsset {
    var assetID: UUID = UUID()
    var name: String
    var category: String = "Property"
    var currentValue: Double
    var mortgageBalance: Double
    var updatedAt: Date

    init(name: String, currentValue: Double, mortgageBalance: Double, category: String = "Property") {
        self.assetID = UUID()
        self.name = name
        self.category = category
        self.currentValue = currentValue
        self.mortgageBalance = mortgageBalance
        self.updatedAt = .now
    }

    var equity: Double { currentValue - (["Property", "Vehicle"].contains(category) ? mortgageBalance : 0) }
}

@Model
final class AssetPayment {
    var assetID: UUID
    var paymentType: String
    var date: Date
    var amount: Double
    var balanceAdjustment: Double? = nil

    init(assetID: UUID, paymentType: String, date: Date = .now, amount: Double, balanceAdjustment: Double? = nil) {
        self.assetID = assetID
        self.paymentType = paymentType
        self.date = date
        self.amount = amount
        self.balanceAdjustment = balanceAdjustment
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var holdings: [Holding]
    @Query private var cashAccounts: [CashAccount]
    @Query private var properties: [PropertyAsset]
    @Query private var pensionBalances: [PensionBalance]
    @Query(sort: \PortfolioSnapshot.capturedAt) private var snapshots: [PortfolioSnapshot]
    @Environment(\.scenePhase) private var scenePhase
    @State private var isRefreshing = false
    @AppStorage("portfolioLastPriceRefreshTimestamp") private var lastPriceRefreshTimestamp = 0.0
    @State private var selectedTab: PortfolioTab = .overview
    @State private var overflowReturnTab: PortfolioTab?
    @State private var isLocked = UserDefaults.standard.bool(forKey: "portfolioAppLockEnabled")
    @State private var isAuthenticating = false
    @State private var isNumbersHidden = false
    @State private var isUnlockingNumbers = false
    @AppStorage("portfolioAlwaysStartInPrivacyMode") private var alwaysStartInPrivacyMode = false
    @AppStorage("portfolioAppLockEnabled") private var appLockEnabled = false
    @AppStorage("portfolioAppearance") private var appearance = "dark"
    @AppStorage("portfolioTabOrder") private var tabOrderStorage = PortfolioTab.defaultOrder.joined(separator: "|")
    @AppStorage("portfolioSnapshotSchemaVersion") private var snapshotSchemaVersion = 1
    private var orderedTabs: [PortfolioTab] {
        let stored = tabOrderStorage.split(separator: "|").compactMap { value -> PortfolioTab? in
            PortfolioTab(rawValue: String(value) == "Stocks ISA" ? "ISAs" : String(value))
        }
        let valid = stored.isEmpty ? PortfolioTab.defaultOrder.compactMap(PortfolioTab.init(rawValue:)) : stored
        return Array(([.overview] + valid.filter { $0 != .overview }).prefix(6))
    }

    private var hiddenTabs: [PortfolioTab] { PortfolioTab.allCases.filter { !orderedTabs.contains($0) && $0 != .overview } }

    private func selectTab(_ tab: PortfolioTab) {
        if hiddenTabs.contains(tab) {
            overflowReturnTab = selectedTab
        } else {
            overflowReturnTab = nil
        }
        selectedTab = tab
    }
    private var investmentValue: Double { holdings.reduce(0) { $0 + $1.marketValue } }
    private var activeCashAccounts: [CashAccount] { cashAccounts.filter { !$0.isClosed } }
    private var cashValue: Double { activeCashAccounts.reduce(0) { $0 + $1.netBalance } }
    private var propertyEquity: Double { properties.reduce(0) { $0 + $1.equity } }
    private var pensionValue: Double { pensionBalances.reduce(0) { $0 + $1.totalValue } }
    private var totalValue: Double { investmentValue + cashValue + propertyEquity + pensionValue }

    var body: some View {
        ZStack {
            PortfolioAtmosphere().ignoresSafeArea()
            tabContent(for: selectedTab)
                .environment(\.portfolioSectionAccent, selectedTab.accentColor)
                .tint(selectedTab.accentColor)
                // Add a real trailing margin to every descendant ScrollView/List's
                // scrollable content. Safe-area padding alone does not move the final row
                // far enough above this floating bar on all section layouts.
                .contentMargins(.bottom, 100, for: .scrollContent)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottomNavigationBar
                }
            .overlay(alignment: .topLeading) {
                if hiddenTabs.contains(selectedTab) && selectedTab != .pension && selectedTab != .financialIndependence {
                    Button {
                        selectTab(overflowReturnTab ?? .overview)
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.leading, 16)
                    .padding(.top, 8)
                }
            }
            .environment(\.portfolioNumbersHidden, isNumbersHidden)
            if appLockEnabled && isLocked {
                PortfolioLockView(onUnlock: authenticate).transition(.opacity).zIndex(10)
            }
        }
        .preferredColorScheme(appearance == "light" ? .light : (appearance == "dark" ? .dark : nil))
        .onAppear {
            if alwaysStartInPrivacyMode { isNumbersHidden = true }
            if appLockEnabled && isLocked { authenticate() }
        }
        .onChange(of: appLockEnabled) { _, enabled in
            isLocked = enabled
            if enabled { authenticate() }
            else { isAuthenticating = false }
        }
        .onChange(of: scenePhase) { _, phase in
            guard appLockEnabled else { return }
            switch phase {
            case .background:
                isLocked = true
                isAuthenticating = false
            case .inactive:
                // Face ID itself briefly makes the app inactive. Do not relock
                // or start another prompt while that authentication is running.
                if !isAuthenticating { isLocked = true }
            case .active:
                if isLocked && !isAuthenticating { authenticate() }
            @unknown default:
                break
            }
        }
        .task {
            resetSnapshotHistoryIfNeeded()
            await refreshPrices()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 900_000_000_000)
                if !Task.isCancelled { await refreshPrices() }
            }
        }
    }

    private func authenticateNumbers() {
        guard !isUnlockingNumbers else { return }
        isUnlockingNumbers = true
        let context = LAContext()
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            isUnlockingNumbers = false
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Reveal your portfolio values") { success, _ in
            DispatchQueue.main.async {
                isUnlockingNumbers = false
                if success { isNumbersHidden = false }
            }
        }
    }

    private func authenticate() {
        guard appLockEnabled else { isLocked = false; return }
        guard !isAuthenticating else { return }
        isAuthenticating = true
        let context = LAContext()
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            isAuthenticating = false
            isLocked = true
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your portfolio") { success, _ in
            DispatchQueue.main.async {
                isAuthenticating = false
                if success && scenePhase == .active { isLocked = false }
                else { isLocked = true }
            }
        }
    }

    @ViewBuilder
    private func tabContent(for tab: PortfolioTab) -> some View {
        switch tab {
        case .overview:
            OverviewTabView(holdings: holdings, cashAccounts: activeCashAccounts, properties: properties,
                            snapshots: snapshots, totalValue: totalValue, pensionValue: pensionValue, isRefreshing: isRefreshing,
                            isNumbersHidden: $isNumbersHidden, onUnlockNumbers: authenticateNumbers,
                            refreshAction: { await refreshPrices(force: true) }, hiddenTabs: hiddenTabs, onSelectTab: selectTab)
        case .stocks:
            HoldingSectionView(title: tab.rawValue, account: "Stocks GIA", holdings: holdings,
                               snapshots: snapshots, allowImport: true, accountType: "Stocks GIA",
                               isRefreshing: isRefreshing, refreshAction: { await refreshPrices(force: true) },
                               onShowPension: { selectTab(.pension) })
        case .stocksISA:
            HoldingSectionView(title: tab.rawValue, account: "Stocks ISA", holdings: holdings,
                               snapshots: snapshots, allowImport: true, accountType: "Stocks ISA",
                               isRefreshing: isRefreshing, refreshAction: { await refreshPrices(force: true) },
                               onShowPension: { selectTab(.pension) }, cashISAAccounts: activeCashAccounts.filter { ["Cash ISA", "Lifetime ISA"].contains($0.accountType) })
        case .cash:
            CashTabView(accounts: activeCashAccounts, snapshots: snapshots, onShowPension: { selectedTab = .pension })
        case .crypto:
            HoldingSectionView(title: tab.rawValue, account: "Crypto", holdings: holdings,
                               snapshots: snapshots, allowImport: false, accountType: "Crypto",
                               isRefreshing: isRefreshing, refreshAction: { await refreshPrices(force: true) },
                               onShowPension: { selectedTab = .pension })
        case .property:
            PropertyTabView(properties: properties, snapshots: snapshots, onShowPension: { selectedTab = .pension })
        case .pension:
            PensionTabView(pensions: pensionBalances, snapshots: snapshots,
                           onBack: { selectTab(overflowReturnTab ?? .overview) })
        case .financialIndependence:
            FinancialIndependenceView(
                accessibleAssets: holdings.filter { $0.assetType == "Crypto" || !["Stocks ISA", "Lifetime ISA"].contains($0.accountType ?? "") }.reduce(0) { $0 + $1.marketValue } + activeCashAccounts.reduce(0) { $0 + $1.netBalance },
                pensionAssets: pensionValue,
                onBack: { selectTab(overflowReturnTab ?? .overview) }
            )
        }
    }

    @MainActor
    private func resetSnapshotHistoryIfNeeded() {
        guard snapshotSchemaVersion < 2 else { return }
        for snapshot in snapshots { modelContext.delete(snapshot) }
        try? modelContext.save()
        snapshotSchemaVersion = 2
    }

    @MainActor
    private func refreshPrices(force: Bool = false) async {
        if isRefreshing && force {
            while isRefreshing && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        guard !isRefreshing, !Task.isCancelled else { return }
        let eligible = holdings.filter {
            $0.assetType != "Cash" && $0.assetType != "Other" &&
            ($0.assetType != "Managed funds" || !$0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        guard !eligible.isEmpty else {
            recordSnapshot()
            lastPriceRefreshTimestamp = Date.now.timeIntervalSince1970
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        let service = MarketPriceService()
        for holding in eligible {
            holding.lastRefreshAttemptAt = .now
            do {
                let quote = try await service.priceInGBP(for: holding.symbol, name: holding.name)
                holding.currentPrice = quote.gbp
                holding.currency = "GBP"
                holding.updatedAt = .now
                holding.quoteTimestamp = quote.quoteTimestamp
                holding.quoteRetrievedAt = .now
                holding.quoteSource = quote.sourceName + " · " + quote.marketStatus
                holding.lastRefreshError = nil
            } catch {
                holding.lastRefreshError = error.localizedDescription
                // Keep the last good price and its original quote timestamp.
            }
        }
        recordSnapshot()
        lastPriceRefreshTimestamp = Date.now.timeIntervalSince1970
    }

    @MainActor
    private func recordSnapshot() {
        let stocks = holdings.filter { $0.assetType != "Crypto" && !["Stocks ISA", "Lifetime ISA"].contains($0.accountType ?? "") }.reduce(0) { $0 + $1.marketValue }
        let isa = holdings.filter { ["Stocks ISA", "Lifetime ISA"].contains($0.accountType ?? "") && $0.assetType != "Crypto" }.reduce(0) { $0 + $1.marketValue } + cashAccounts.filter { !$0.isClosed && ["Cash ISA", "Lifetime ISA"].contains($0.accountType) }.reduce(0) { $0 + $1.netBalance }
        let cash = cashAccounts.filter { !$0.isClosed && !["Cash ISA", "Lifetime ISA"].contains($0.accountType) }.reduce(0) { $0 + $1.netBalance }
        let crypto = holdings.filter { $0.assetType == "Crypto" }.reduce(0) { $0 + $1.marketValue }
        let property = properties.reduce(0) { $0 + $1.equity }
        let pension = pensionBalances.reduce(0) { $0 + $1.totalValue }
        let total = stocks + isa + cash + crypto + property + pension
        let now = Date.now
        guard total > 0 else { return }
        var descriptor = FetchDescriptor<PortfolioSnapshot>(sortBy: [SortDescriptor(\PortfolioSnapshot.capturedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        if let latest = try? modelContext.fetch(descriptor).first,
           now.timeIntervalSince(latest.capturedAt) < 15 * 60 {
            latest.capturedAt = now
            latest.totalValue = total
            latest.stocksValue = stocks
            latest.stocksISAValue = isa
            latest.cashValue = cash
            latest.cryptoValue = crypto
            latest.propertyValue = property
            latest.pensionValue = pension
            latest.totalCostBasis = holdings.reduce(0) { $0 + $1.costBasis }
        } else {
            modelContext.insert(PortfolioSnapshot(capturedAt: now, totalValue: total,
                totalCostBasis: holdings.reduce(0) { $0 + $1.costBasis },
                stocksValue: stocks, stocksISAValue: isa, cashValue: cash,
                cryptoValue: crypto, propertyValue: property, pensionValue: pension))
        }
        try? modelContext.save()
        try? modelContext.save()
    }

    private var bottomNavigationBar: some View {
        HStack(spacing: 3) {
            ForEach(orderedTabs) { tab in
                let isSelected = selectedTab == tab
                Button { selectTab(tab) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                            .frame(height: 21)
                        Text(tab.rawValue)
                            .font(.system(size: 9, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.65)
                    }
                    .foregroundStyle(isSelected ? tab.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 8)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(Color.white.opacity(0.085))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .stroke(tab.accentColor.opacity(0.22), lineWidth: 0.8)
                                }
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.rawValue)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .portfolioGlass(cornerRadius: 25)
        .shadow(color: .black.opacity(0.28), radius: 18, y: 7)
        .padding(.horizontal, 13)
        .padding(.top, 7)
        .padding(.bottom, 6)
        // Let the Liquid Glass material reveal the content behind the navigation.
        // Avoid an opaque safe-area fill, which would defeat the translucent effect.
        .background(.clear)
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: selectedTab)
    }

}

private struct MoreMenuButton: View {
    let hiddenTabs: [PortfolioTab]
    let onSelectTab: (PortfolioTab) -> Void
    let onShowSettings: () -> Void
    let showsSettings: Bool

    var body: some View {
        Menu {
            ForEach(hiddenTabs) { tab in
                Button { onSelectTab(tab) } label: {
                    Label(tab.rawValue, systemImage: tab.symbol)
                }
            }
            if showsSettings {
                if !hiddenTabs.isEmpty { Divider() }
                Button(action: onShowSettings) {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More sections and settings")
    }
}

private struct PortfolioLockView: View {
    let onUnlock: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill").font(.system(size: 42)).foregroundStyle(.tint)
            Text("Portfolio locked").font(.title2.bold())
            Text("Authenticate to view your financial information.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(action: onUnlock) {
                Label("Unlock with Face ID or passcode", systemImage: "faceid")
                    .font(.headline).frame(maxWidth: .infinity).padding()
                    .background(PortfolioDesign.gold, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.black)
            }
        }
        .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial).ignoresSafeArea()
    }
}

private struct OverviewTabView: View {
    @Environment(\.portfolioSectionAccent) private var sectionAccent
    @Environment(\.colorScheme) private var colorScheme
    private var goldAccent: Color {
        colorScheme == .light ? Color(red: 0.62, green: 0.40, blue: 0.12) : PortfolioDesign.gold
    }
    let holdings: [Holding]
    let cashAccounts: [CashAccount]
    let properties: [PropertyAsset]
    let snapshots: [PortfolioSnapshot]
    let totalValue: Double
    let pensionValue: Double
    let isRefreshing: Bool
    @Binding var isNumbersHidden: Bool
    let onUnlockNumbers: () -> Void
    let refreshAction: () async -> Void
    let hiddenTabs: [PortfolioTab]
    let onSelectTab: (PortfolioTab) -> Void
    @State private var showingSettings = false
    private let orderedOverviewSections = ["netWorth", "liquidAssets", "breakdown", "history"]
    private var stocks: Double { holdings.filter { $0.assetType != "Crypto" && !["Stocks ISA", "Lifetime ISA"].contains($0.accountType ?? "") }.reduce(0) { $0 + $1.marketValue } }
    private var isa: Double { holdings.filter { ["Stocks ISA", "Lifetime ISA"].contains($0.accountType ?? "") && $0.assetType != "Crypto" }.reduce(0) { $0 + $1.marketValue } + cashAccounts.filter { !$0.isClosed && ["Cash ISA", "Lifetime ISA"].contains($0.accountType) }.reduce(0) { $0 + $1.netBalance } }
    private var crypto: Double { holdings.filter { $0.assetType == "Crypto" }.reduce(0) { $0 + $1.marketValue } }
    private var cash: Double { cashAccounts.filter { !$0.isClosed && !["Cash ISA", "Lifetime ISA"].contains($0.accountType) }.reduce(0) { $0 + $1.netBalance } }
    private var equity: Double { properties.reduce(0) { $0 + $1.equity } }
    private var sortedBreakdown: [(title: String, value: Double, icon: String)] {
        [
            ("Stocks · GIA", stocks, "chart.line.uptrend.xyaxis"),
            ("ISAs", isa, "building.columns"),
            ("Cash", cash, "banknote"),
            ("Crypto", crypto, "bitcoinsign.circle"),
            ("Property & valuables", equity, "house"),
            ("Pension", pensionValue, "banknote")
        ].sorted { $0.value > $1.value }
    }
    private var historyPoints: [PortfolioHistoryPoint] {
        snapshots.compactMap { point in
            guard let stocks = point.stocksValue, let isa = point.stocksISAValue,
                  let cash = point.cashValue, let crypto = point.cryptoValue,
                  let property = point.propertyValue else { return nil }
            return PortfolioHistoryPoint(date: point.capturedAt, value: stocks + isa + cash + crypto + property + (point.pensionValue ?? 0))
        }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !holdings.isEmpty { PriceFreshnessOverview(holdings: holdings) }
                    ForEach(orderedOverviewSections, id: \.self) { section in
                        overviewSection(section)
                    }
                }
                .padding(18)
            }
            .background(colorScheme == .light ? Color(uiColor: .systemBackground) : PortfolioDesign.background)
            .navigationTitle("Overview")
            .toolbarColorScheme(colorScheme == .light ? .light : .dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    MoreMenuButton(
                        hiddenTabs: hiddenTabs,
                        onSelectTab: onSelectTab,
                        onShowSettings: { showingSettings = true },
                        showsSettings: !isNumbersHidden
                    )
                }
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await refreshAction() }
                        } label: {
                            if isRefreshing { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.clockwise") }
                        }
                        .disabled(isRefreshing)
                        .accessibilityLabel("Refresh prices")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
        }
    }
    @ViewBuilder
    private func overviewSection(_ section: String) -> some View {
        switch section {
        case "netWorth":
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Label("PRIVATE WEALTH", systemImage: "crown").font(.caption.weight(.bold)).tracking(1.5)
                        .foregroundStyle(goldAccent)
                    Spacer()
                    if isNumbersHidden {
                        Image(systemName: "eye.slash.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("Privacy mode enabled")
                    }
                    Image(systemName: "sparkle").font(.caption).foregroundStyle(goldAccent.opacity(0.8))
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("TOTAL NET WORTH").font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(.secondary)
                    Button {
                        if isNumbersHidden { onUnlockNumbers() } else { isNumbersHidden = true }
                    } label: {
                        PrivacyText(value: totalValue.formatted(.currency(code: "GBP")))
                            .font(.system(size: 42, weight: .bold, design: .rounded))
                            .foregroundStyle(goldAccent).minimumScaleFactor(0.58).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Total net worth. Tap to hide portfolio values.")
                }
                Rectangle().fill(goldAccent.opacity(0.22)).frame(height: 1)
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("24-HOUR PERFORMANCE").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(.secondary)
                        DailyChangeSummary(change: portfolioDailyChange(snapshots: snapshots, currentValue: totalValue) { point in
                            guard let stocks = point.stocksValue, let isa = point.stocksISAValue, let cash = point.cashValue, let crypto = point.cryptoValue, let property = point.propertyValue else { return nil }
                            return stocks + isa + cash + crypto + property + (point.pensionValue ?? 0)
                        })
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 15, weight: .bold))
                        .foregroundStyle(goldAccent).padding(10)
                        .background(goldAccent.opacity(0.10), in: Circle())
                }
                Text("Your complete portfolio across investments, savings, property and pension.")
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    onSelectTab(.financialIndependence)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "target").font(.system(size: 17, weight: .semibold))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Financial Independence").font(.subheadline.weight(.semibold))
                            Text("Plan your path to financial freedom").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(goldAccent)
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(goldAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(goldAccent.opacity(0.22), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the Financial Independence dashboard and scenario simulator")

            }
            .padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .portfolioGlass(cornerRadius: 25)
            .overlay {
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .stroke(goldAccent.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: goldAccent.opacity(0.10), radius: 24, y: 9)
        case "liquidAssets":
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("LIQUID ASSETS", systemImage: "waveform.path.ecg").font(.caption.weight(.bold)).tracking(1.2)
                        .foregroundStyle(sectionAccent)
                    Spacer()
                    Text("AVAILABLE & INVESTED").font(.system(size: 8, weight: .bold)).tracking(0.8).foregroundStyle(.tertiary)
                }
                PrivacyText(value: (stocks + isa + cash + crypto).formatted(.currency(code: "GBP")))
                    .font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.primary)
                    .minimumScaleFactor(0.65).lineLimit(1)
                DailyChangeSummary(change: portfolioDailyChange(snapshots: snapshots, currentValue: stocks + isa + cash + crypto) { point in
                    guard let stocks = point.stocksValue, let isa = point.stocksISAValue,
                          let cash = point.cashValue, let crypto = point.cryptoValue else { return nil }
                    return stocks + isa + cash + crypto
                })
                HStack(spacing: 0) {
                    metricCell(title: "MARKET INVESTMENTS", value: stocks + isa + crypto, icon: "chart.line.uptrend.xyaxis")
                    Rectangle().fill(PortfolioDesign.outline).frame(width: 1, height: 34).padding(.horizontal, 14)
                    metricCell(title: "CASH & SAVINGS", value: cash, icon: "banknote")
                }
            }
            .padding(19).frame(maxWidth: .infinity, alignment: .leading)
            .portfolioGlass(cornerRadius: 22)
        case "breakdown":
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Asset allocation").font(.title3.bold())
                    Spacer()
                    Text("BY VALUE").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(.tertiary)
                }
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        ForEach(sortedBreakdown, id: \.title) { item in
                            if item.value > 0 && totalValue > 0 {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(breakdownColor(item.title))
                                    .frame(width: max(3, proxy.size.width * item.value / totalValue))
                            }
                        }
                    }
                }.frame(height: 9)
                ForEach(sortedBreakdown, id: \.title) { item in
                    breakdownRow(item.title, value: item.value, total: totalValue, icon: item.icon)
                }
            }
            .padding(19).portfolioGlass(cornerRadius: 22)
        default:
            PortfolioHistoryChart(title: "Overall portfolio history", points: historyPoints)
        }
    }

    private func metricCell(title: String, value: Double, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon).font(.system(size: 9, weight: .bold)).tracking(0.5)
                .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            PrivacyText(value: value.formatted(.currency(code: "GBP")))
                .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func breakdownColor(_ title: String) -> Color {
        switch title {
        case "Stocks · GIA": return Color(red: 0.30, green: 0.72, blue: 0.95)
        case "ISAs": return Color(red: 0.12, green: 0.94, blue: 0.48)
        case "Cash": return Color(red: 0.12, green: 0.94, blue: 0.48)
        case "Crypto": return Color(red: 0.95, green: 0.62, blue: 0.28)
        case "Property & valuables": return goldAccent
        default: return Color(red: 0.68, green: 0.58, blue: 0.92)
        }
    }

    private func breakdownRow(_ title: String, value: Double, total: Double, icon: String) -> some View {
        let change = portfolioDailyChange(snapshots: snapshots, currentValue: value) { point in
            switch title {
            case "Stocks · GIA": return point.stocksValue
            case "ISAs": return point.stocksISAValue
            case "Cash": return point.cashValue
            case "Crypto": return point.cryptoValue
            case "Property & valuables": return point.propertyValue
            case "Pension": return point.pensionValue
            default: return nil
            }
        }
        return VStack(spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(breakdownColor(title)).frame(width: 30, height: 30)
                    .background(breakdownColor(title).opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium))
                    Text(total > 0 ? String(format: "%.1f%% of portfolio", value / total * 100) : "0% of portfolio")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    PrivacyText(value: value.formatted(.currency(code: "GBP")))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                    if !isNumbersHidden {
                        DailyChangeSummary(change: change)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(breakdownColor(title)).frame(width: proxy.size.width * (total > 0 ? max(0, min(1, value / total)) : 0))
                }
            }.frame(height: 4).padding(.leading, 40)
        }
    }
}



private struct FinancialIndependenceView: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let accessibleAssets: Double
    let pensionAssets: Double
    let onBack: () -> Void

    @State private var currentAge = 27.0
    @State private var targetRetirementAge = 40.0
    @State private var annualContribution = 12000.0
    @State private var annualPensionContribution = 7800.0
    @State private var annualSpending = 30000.0
    @State private var annualReturn = 5.0
    @State private var withdrawalRate = 4.0

    private var targetPortfolio: Double {
        annualSpending / max(withdrawalRate / 100, 0.005)
    }
    private var yearsToRetirement: Int {
        max(0, Int(targetRetirementAge - currentAge))
    }
    private func projected(_ starting: Double, contribution: Double, years: Int) -> Double {
        guard years > 0 else { return starting }
        return (0..<years).reduce(starting) { value, _ in
            value * (1 + annualReturn / 100) + contribution
        }
    }
    private var projectedAccessible: Double {
        projected(accessibleAssets, contribution: annualContribution, years: yearsToRetirement)
    }
    private var projectedPension: Double {
        projected(pensionAssets, contribution: annualPensionContribution, years: yearsToRetirement)
    }
    private var projectedWithdrawal: Double {
        projectedAccessible * withdrawalRate / 100
    }
    private var estimatedFIYears: Int? {
        if accessibleAssets >= targetPortfolio { return 0 }
        guard annualContribution > 0 || annualReturn > 0 else { return nil }
        for years in 1...80 where projected(accessibleAssets, contribution: annualContribution, years: years) >= targetPortfolio {
            return years
        }
        return nil
    }
    private var estimatedFIAge: Int? {
        estimatedFIYears.map { Int(currentAge) + $0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("YOUR FINANCIAL INDEPENDENCE PLAN")
                            .font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(PortfolioDesign.gold)
                        Text("Make work optional.")
                            .font(.title2.bold())
                        Text("Model when your investments could support your lifestyle, while keeping pension wealth separate until it becomes accessible.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(19).frame(maxWidth: .infinity, alignment: .leading)
                    .portfolioGlass(cornerRadius: 22)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Current position").font(.title3.bold())
                        HStack(spacing: 10) {
                            fiMetric(title: "ACCESSIBLE ASSETS", value: accessibleAssets, tint: PortfolioDesign.gold)
                            fiMetric(title: "PENSION", value: pensionAssets, tint: .cyan)
                        }
                        Text("Accessible assets include your GIA, ISAs, crypto and cash. Property equity is excluded. Pension assets are shown separately and are not counted towards your early-retirement target.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(17).portfolioGlass(cornerRadius: 20)

                    VStack(alignment: .leading, spacing: 14) {
                        Text("Financial independence target").font(.title3.bold())
                        HStack(alignment: .firstTextBaseline) {
                            Text("Target portfolio").font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            PrivacyText(value: targetPortfolio.formatted(.currency(code: "GBP").precision(.fractionLength(0))))
                                .font(.title2.bold()).monospacedDigit()
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text("Annual spending").font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            PrivacyText(value: annualSpending.formatted(.currency(code: "GBP").precision(.fractionLength(0))))
                                .font(.headline).monospacedDigit()
                        }
                        Slider(value: $annualSpending, in: 10000...100000, step: 1000)
                            .tint(PortfolioDesign.gold)
                        HStack(alignment: .firstTextBaseline) {
                            Text("Withdrawal rate").font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.1f%%", withdrawalRate)).font(.headline).monospacedDigit()
                        }
                        Slider(value: $withdrawalRate, in: 2.5...5.0, step: 0.25)
                            .tint(PortfolioDesign.gold)
                        Text("The target is annual spending divided by your chosen withdrawal rate. This is an illustrative planning assumption, not a guaranteed safe withdrawal rate.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(17).portfolioGlass(cornerRadius: 20)

                    VStack(alignment: .leading, spacing: 14) {
                        Text("Growth assumptions").font(.title3.bold())
                        fiSlider(title: "Current age", value: $currentAge, range: 18...65, step: 1, format: "%.0f")
                        fiSlider(title: "Target retirement age", value: $targetRetirementAge, range: 18...70, step: 1, format: "%.0f")
                        fiSlider(title: "Annual investment return", value: $annualReturn, range: 0...10, step: 0.25, format: "%.2f%%")
                        fiSlider(title: "Annual accessible contributions", value: $annualContribution, range: 0...100000, step: 1000, currency: true)
                        fiSlider(title: "Annual pension contributions", value: $annualPensionContribution, range: 0...50000, step: 500, currency: true)
                        Text("Contributions are assumed to be added at each year-end. Returns are nominal, constant and before inflation, fees and tax.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(17).portfolioGlass(cornerRadius: 20)

                    VStack(alignment: .leading, spacing: 13) {
                        Text("Projection at retirement").font(.title3.bold())
                        HStack {
                            fiMetric(title: "ACCESSIBLE", value: projectedAccessible, tint: PortfolioDesign.gold)
                            fiMetric(title: "PENSION", value: projectedPension, tint: .cyan)
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text("Potential annual withdrawal").font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            PrivacyText(value: projectedWithdrawal.formatted(.currency(code: "GBP").precision(.fractionLength(0))))
                                .font(.headline).monospacedDigit()
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text("Target portfolio").font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            PrivacyText(value: targetPortfolio.formatted(.currency(code: "GBP").precision(.fractionLength(0))))
                                .font(.headline).monospacedDigit()
                        }
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule().fill(PortfolioDesign.gold)
                                    .frame(width: proxy.size.width * min(1, max(0, projectedAccessible / max(targetPortfolio, 1))))
                            }
                        }.frame(height: 8)
                        Text(projectedAccessible >= targetPortfolio
                             ? "Your projected accessible portfolio reaches the target by age \(Int(targetRetirementAge))."
                             : "At age \(Int(targetRetirementAge)), the projected accessible portfolio is \((targetPortfolio - projectedAccessible).formatted(.currency(code: "GBP").precision(.fractionLength(0)))) below your target.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(17).portfolioGlass(cornerRadius: 20)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Estimated financial independence age").font(.title3.bold())
                        if let age = estimatedFIAge {
                            Text("Around age \(age)").font(.system(size: 30, weight: .bold, design: .rounded))
                                .foregroundStyle(PortfolioDesign.gold)
                            Text("Based on your accessible assets, annual contributions, assumed return and spending target. Pension assets are excluded from this early-access estimate.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Not reached within 80 years using these assumptions.")
                                .font(.subheadline.weight(.semibold))
                            Text("Try increasing contributions or adjusting your spending and return assumptions.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(17).portfolioGlass(cornerRadius: 20)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scenario comparison").font(.title3.bold())
                        ForEach([35, 40, 45], id: \.self) { age in
                            let years = max(0, age - Int(currentAge))
                            let accessible = projected(accessibleAssets, contribution: annualContribution, years: years)
                            let pension = projected(pensionAssets, contribution: annualPensionContribution, years: years)
                            HStack {
                                Text("Age \(age)").font(.subheadline.weight(.semibold)).frame(width: 55, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    PrivacyText(value: accessible.formatted(.currency(code: "GBP").precision(.fractionLength(0))))
                                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                                    HStack(spacing: 3) {
                                        Text("Accessible · Pension")
                                        PrivacyText(value: pension.formatted(.currency(code: "GBP").precision(.fractionLength(0))))
                                    }.font(.caption2).foregroundStyle(.secondary)
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(accessible >= targetPortfolio ? "Target met" : "Below target")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(accessible >= targetPortfolio ? Color.green : Color.secondary)
                            }
                            if age != 45 { Divider().overlay(PortfolioDesign.outline) }
                        }
                    }
                    .padding(17).portfolioGlass(cornerRadius: 20)
                }
                .padding(18)
            }
            .background(PortfolioDesign.background)
            .navigationTitle("Financial Independence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onBack) { Label("Back", systemImage: "chevron.left") }
                }
            }
        }
    }

    private func fiMetric(title: String, value: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption2.weight(.bold)).tracking(0.7).foregroundStyle(.secondary)
            PrivacyText(value: value.formatted(.currency(code: "GBP").precision(.fractionLength(0))))
                .font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func fiSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, format: String = "%.0f", currency: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(currency ? value.wrappedValue.formatted(.currency(code: "GBP").precision(.fractionLength(0))) : String(format: format, value.wrappedValue))
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            Slider(value: value, in: range, step: step).tint(PortfolioDesign.gold)
        }
    }
}

private struct PensionTabView: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let pensions: [PensionBalance]
    let snapshots: [PortfolioSnapshot]
    let onBack: () -> Void
    @State private var showingAdd = false
    private var value: Double { pensions.reduce(0) { $0 + $1.totalValue } }
    private var sortedPensions: [PensionBalance] { pensions.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        PrivacyText(value: value.formatted(.currency(code: "GBP")))
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                        DailyChangeSummary(change: portfolioDailyChange(snapshots: snapshots, currentValue: value) { $0.pensionValue })
                        Text(pensions.count == 1 ? "Total value across 1 pension" : "Total value across \(pensions.count) pensions")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
                Section {
                    PortfolioHistoryChart(title: "Pension value over time",
                        points: snapshots.compactMap { point in point.pensionValue.map { PortfolioHistoryPoint(date: point.capturedAt, value: $0) } })
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if sortedPensions.count > 1 {
                    Section("Pensions") {
                        ForEach(sortedPensions) { pension in
                            NavigationLink { PensionDetailView(pension: pension) } label: { PensionFolderRow(pension: pension) }
                        }
                    }
                } else if let pension = sortedPensions.first {
                    Section("Pension") {
                        NavigationLink { PensionDetailView(pension: pension) } label: { PensionFolderRow(pension: pension) }
                    }
                } else {
                    ContentUnavailableView("No pensions yet", systemImage: "building.columns",
                        description: Text("Tap + to add your first pension."))
                }
            }
            .navigationTitle("Pension")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onBack) {
                        Label("Back", systemImage: "chevron.left")
                    }
                }
                if !numbersHidden {
                    ToolbarItem(placement: .topBarTrailing) { Button { showingAdd = true } label: { Image(systemName: "plus") } }
                }
            }
            .sheet(isPresented: $showingAdd) { PensionValueFormView(pension: nil) }
        }
    }
}

private struct PensionFolderRow: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let pension: PensionBalance
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "building.columns.fill").font(.system(size: 26))
                .foregroundStyle(Color.accentColor).frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 4) {
                Text(numbersHidden ? "Hidden pension" : pension.name).font(.subheadline.weight(.semibold))
                Text("Pension").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PrivacyText(value: pension.totalValue.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
        }.padding(.vertical, 5)
    }
}

private struct PensionDetailView: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let pension: PensionBalance
    @State private var showingEdit = false
    var body: some View {
        List {
            Section("Valuation") {
                LabeledContent("Current value") { PrivacyText(value: pension.totalValue.formatted(.currency(code: "GBP"))) }
                LabeledContent("Last updated", value: pension.updatedAt.formatted(date: .abbreviated, time: .omitted))
            }
            Section {
                if !numbersHidden { Button("Edit pension") { showingEdit = true } }
                Button("Delete pension", role: .destructive) { modelContext.delete(pension); dismiss() }
            }
        }
        .navigationTitle(pension.name)
        .sheet(isPresented: $showingEdit) { PensionValueFormView(pension: pension) }
    }
}

private struct PensionValueFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let pension: PensionBalance?
    @State private var name: String
    @State private var value: String
    init(pension: PensionBalance?) {
        self.pension = pension
        _name = State(initialValue: pension?.name ?? "")
        _value = State(initialValue: pension.map { String($0.totalValue) } ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Pension") {
                    TextField("Pension provider / name", text: $name)
                    TextField("Current value (£)", text: $value).keyboardType(.decimalPad)
                }
            }
            .navigationTitle(pension == nil ? "Add pension" : "Edit pension")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (Double(value) ?? -1) < 0 || Double(value) == nil)
                }
            }
        }
    }
    private func save() {
        guard let amount = Double(value), amount >= 0 else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pension {
            pension.name = trimmedName
            pension.totalValue = amount
            pension.updatedAt = .now
        } else {
            modelContext.insert(PensionBalance(name: trimmedName, totalValue: amount))
        }
        dismiss()
    }
}

private struct PortfolioExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
private struct PortfolioBackup: Codable {
    struct HoldingRecord: Codable { var name:String;var symbol:String;var assetType:String;var units:Double;var averageBuyPrice:Double;var currentPrice:Double;var currency:String;var updatedAt:Date;var externalSource:String?;var externalID:String?;var accountType:String?;var platformName:String?;var manualValue:Double?;var isaAllowanceAllocated:Double?;var isaAllowanceTaxYear:Int?;var quoteTimestamp:Date?;var quoteRetrievedAt:Date?;var quoteSource:String?;var lastRefreshAttemptAt:Date?;var lastRefreshError:String?;init(_ x:Holding){name=x.name;symbol=x.symbol;assetType=x.assetType;units=x.units;averageBuyPrice=x.averageBuyPrice;currentPrice=x.currentPrice;currency=x.currency;updatedAt=x.updatedAt;externalSource=x.externalSource;externalID=x.externalID;accountType=x.accountType;platformName=x.platformName;manualValue=x.manualValue;isaAllowanceAllocated=x.isaAllowanceAllocated;isaAllowanceTaxYear=x.isaAllowanceTaxYear;quoteTimestamp=x.quoteTimestamp;quoteRetrievedAt=x.quoteRetrievedAt;quoteSource=x.quoteSource;lastRefreshAttemptAt=x.lastRefreshAttemptAt;lastRefreshError=x.lastRefreshError}}
    struct TransactionRecord: Codable {var holdingSymbol:String;var holdingName:String;var type:String;var date:Date;var units:Double;var unitPrice:Double;var fee:Double;var cashAmount:Double;var realisedProfitLoss:Double;var notes:String;var importSource:String?;var importID:String?;init(_ x:PortfolioTransaction){holdingSymbol=x.holdingSymbol;holdingName=x.holdingName;type=x.type;date=x.date;units=x.units;unitPrice=x.unitPrice;fee=x.fee;cashAmount=x.cashAmount;realisedProfitLoss=x.realisedProfitLoss;notes=x.notes;importSource=x.importSource;importID=x.importID}}
    struct SnapshotRecord: Codable {var capturedAt:Date;var totalValue:Double;var totalCostBasis:Double;var stocksValue:Double?;var stocksISAValue:Double?;var cashValue:Double?;var cryptoValue:Double?;var propertyValue:Double?;var pensionValue:Double?;init(_ x:PortfolioSnapshot){capturedAt=x.capturedAt;totalValue=x.totalValue;totalCostBasis=x.totalCostBasis;stocksValue=x.stocksValue;stocksISAValue=x.stocksISAValue;cashValue=x.cashValue;cryptoValue=x.cryptoValue;propertyValue=x.propertyValue;pensionValue=x.pensionValue}}
    struct CashRecord: Codable {var name:String;var balance:Double;var accountType:String;var interestRate:Double?;var maturityDate:Date?;var interestCalculation:String?;var interestPaymentDate:Date?;var monthlyDeposit:Double?;var openedDate:Date?;var numberOfDeposits:Int?;var isaAllowanceAllocated:Double?;var isaAllowanceTaxYear:Int?;var isPromotionalRate:Bool?;var promotionalRateExpiryDate:Date?;var promotionalRateReminderEnabled:Bool?;var isClosed:Bool?;var archivedTaxYear:Int?;var updatedAt:Date;init(_ x:CashAccount){name=x.name;balance=x.balance;accountType=x.accountType;interestRate=x.interestRate;maturityDate=x.maturityDate;interestCalculation=x.interestCalculation;interestPaymentDate=x.interestPaymentDate;monthlyDeposit=x.monthlyDeposit;openedDate=x.openedDate;numberOfDeposits=x.numberOfDeposits;isaAllowanceAllocated=x.isaAllowanceAllocated;isaAllowanceTaxYear=x.isaAllowanceTaxYear;isPromotionalRate=x.isPromotionalRate;promotionalRateExpiryDate=x.promotionalRateExpiryDate;promotionalRateReminderEnabled=x.promotionalRateReminderEnabled;isClosed=x.isClosed;archivedTaxYear=x.archivedTaxYear;updatedAt=x.updatedAt}}
    struct PropertyRecord: Codable {var assetID:UUID;var name:String;var category:String;var currentValue:Double;var mortgageBalance:Double;var updatedAt:Date;init(_ x:PropertyAsset){assetID=x.assetID;name=x.name;category=x.category;currentValue=x.currentValue;mortgageBalance=x.mortgageBalance;updatedAt=x.updatedAt}}
    struct AssetPaymentRecord: Codable {var assetID:UUID;var paymentType:String;var date:Date;var amount:Double;var balanceAdjustment:Double?;init(_ x:AssetPayment){assetID=x.assetID;paymentType=x.paymentType;date=x.date;amount=x.amount;balanceAdjustment=x.balanceAdjustment}}
    struct PensionRecord: Codable {var name:String;var totalValue:Double;var updatedAt:Date;init(_ x:PensionBalance){name=x.name;totalValue=x.totalValue;updatedAt=x.updatedAt}}
    struct PrizeRecord: Codable {var accountName:String;var month:Date;var expectedPrize:Double;var actualPrize:Double;var reinvested:Bool?;var recordedAt:Date;init(_ x:PremiumBondPrize){accountName=x.accountName;month=x.month;expectedPrize=x.expectedPrize;actualPrize=x.actualPrize;reinvested=x.reinvested;recordedAt=x.recordedAt}}
    struct DividendRecord: Codable {var holdingSymbol:String;var holdingName:String;var accountType:String;var paymentDate:Date;var amount:Double;var notes:String;var externalID:String?;var importSource:String?;init(_ x:DividendPayment){holdingSymbol=x.holdingSymbol;holdingName=x.holdingName;accountType=x.accountType;paymentDate=x.paymentDate;amount=x.amount;notes=x.notes;externalID=x.externalID;importSource=x.importSource}}
    struct InterestRecord: Codable {var date:Date;var amount:Double;var notes:String?;var accountName:String?;var sectionKey:String?;var transferredOut:Bool?;init(_ x:CashInterestPayment){date=x.date;amount=x.amount;notes=x.notes;accountName=x.accountName;sectionKey=x.sectionKey;transferredOut=x.transferredOut}}
    var version:Int=1
    var holdings:[HoldingRecord];var transactions:[TransactionRecord];var snapshots:[SnapshotRecord];var cashAccounts:[CashRecord];var properties:[PropertyRecord];var assetPayments:[AssetPaymentRecord];var pensions:[PensionRecord];var prizes:[PrizeRecord];var dividends:[DividendRecord];var interestPayments:[InterestRecord]
    static func make(from c:ModelContext)throws->Data {
        let p=PortfolioBackup(holdings:try c.fetch(FetchDescriptor<Holding>()).map(HoldingRecord.init),transactions:try c.fetch(FetchDescriptor<PortfolioTransaction>()).map(TransactionRecord.init),snapshots:try c.fetch(FetchDescriptor<PortfolioSnapshot>()).map(SnapshotRecord.init),cashAccounts:try c.fetch(FetchDescriptor<CashAccount>()).map(CashRecord.init),properties:try c.fetch(FetchDescriptor<PropertyAsset>()).map(PropertyRecord.init),assetPayments:try c.fetch(FetchDescriptor<AssetPayment>()).map(AssetPaymentRecord.init),pensions:try c.fetch(FetchDescriptor<PensionBalance>()).map(PensionRecord.init),prizes:try c.fetch(FetchDescriptor<PremiumBondPrize>()).map(PrizeRecord.init),dividends:try c.fetch(FetchDescriptor<DividendPayment>()).map(DividendRecord.init),interestPayments:try c.fetch(FetchDescriptor<CashInterestPayment>()).map(InterestRecord.init))
        let e=JSONEncoder();e.dateEncodingStrategy = .iso8601;return try e.encode(p)
    }
    static func restore(data:Data,into c:ModelContext)throws {
        let d=JSONDecoder();d.dateDecodingStrategy = .iso8601;let p=try d.decode(PortfolioBackup.self,from:data);guard p.version == 1 else {throw CocoaError(.fileReadCorruptFile)}
        for x in try c.fetch(FetchDescriptor<Holding>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<PortfolioTransaction>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<PortfolioSnapshot>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<CashAccount>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<PropertyAsset>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<AssetPayment>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<PensionBalance>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<PremiumBondPrize>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<DividendPayment>()){c.delete(x)};for x in try c.fetch(FetchDescriptor<CashInterestPayment>()){c.delete(x)}
        for r in p.holdings {let x=Holding(name:r.name,symbol:r.symbol,assetType:r.assetType,units:r.units,averageBuyPrice:r.averageBuyPrice,currentPrice:r.currentPrice,currency:r.currency,externalSource:r.externalSource,externalID:r.externalID,accountType:r.accountType,platformName:r.platformName);x.updatedAt=r.updatedAt;x.manualValue=r.manualValue;x.isaAllowanceAllocated=r.isaAllowanceAllocated;x.isaAllowanceTaxYear=r.isaAllowanceTaxYear;x.quoteTimestamp=r.quoteTimestamp;x.quoteRetrievedAt=r.quoteRetrievedAt;x.quoteSource=r.quoteSource;x.lastRefreshAttemptAt=r.lastRefreshAttemptAt;x.lastRefreshError=r.lastRefreshError;c.insert(x)}
        for r in p.transactions {c.insert(PortfolioTransaction(holdingSymbol:r.holdingSymbol,holdingName:r.holdingName,type:r.type,date:r.date,units:r.units,unitPrice:r.unitPrice,fee:r.fee,cashAmount:r.cashAmount,realisedProfitLoss:r.realisedProfitLoss,notes:r.notes,importSource:r.importSource,importID:r.importID))}
        for r in p.snapshots {c.insert(PortfolioSnapshot(capturedAt:r.capturedAt,totalValue:r.totalValue,totalCostBasis:r.totalCostBasis,stocksValue:r.stocksValue,stocksISAValue:r.stocksISAValue,cashValue:r.cashValue,cryptoValue:r.cryptoValue,propertyValue:r.propertyValue,pensionValue:r.pensionValue))}
        for r in p.cashAccounts {let x=CashAccount(name:r.name,balance:r.balance,accountType:r.accountType,interestRate:r.interestRate,maturityDate:r.maturityDate);x.interestCalculation=r.interestCalculation;x.interestPaymentDate=r.interestPaymentDate;x.monthlyDeposit=r.monthlyDeposit;x.openedDate=r.openedDate;x.numberOfDeposits=r.numberOfDeposits;x.isaAllowanceAllocated=r.isaAllowanceAllocated;x.isaAllowanceTaxYear=r.isaAllowanceTaxYear;x.isPromotionalRate=r.isPromotionalRate ?? false;x.promotionalRateExpiryDate=r.promotionalRateExpiryDate;x.promotionalRateReminderEnabled=r.promotionalRateReminderEnabled ?? false;x.isClosed=r.isClosed ?? false;x.archivedTaxYear=r.archivedTaxYear;x.updatedAt=r.updatedAt;c.insert(x)}
        for r in p.properties {let x=PropertyAsset(name:r.name,currentValue:r.currentValue,mortgageBalance:r.mortgageBalance,category:r.category);x.assetID=r.assetID;x.updatedAt=r.updatedAt;c.insert(x)}
        for r in p.assetPayments {c.insert(AssetPayment(assetID:r.assetID,paymentType:r.paymentType,date:r.date,amount:r.amount,balanceAdjustment:r.balanceAdjustment))}
        for r in p.pensions {let x=PensionBalance(name:r.name,totalValue:r.totalValue);x.updatedAt=r.updatedAt;c.insert(x)}
        for r in p.prizes {let x=PremiumBondPrize(accountName:r.accountName,month:r.month,expectedPrize:r.expectedPrize,actualPrize:r.actualPrize,reinvested:r.reinvested ?? false);x.recordedAt=r.recordedAt;c.insert(x)}
        for r in p.dividends {c.insert(DividendPayment(holdingSymbol:r.holdingSymbol,holdingName:r.holdingName,accountType:r.accountType,paymentDate:r.paymentDate,amount:r.amount,notes:r.notes,externalID:r.externalID,importSource:r.importSource))}
        for r in p.interestPayments {c.insert(CashInterestPayment(date:r.date,amount:r.amount,notes:r.notes ?? "",accountName:r.accountName,sectionKey:r.sectionKey,transferredOut:r.transferredOut ?? false))}
        try c.save()
    }
}

private struct SnapshotManagementView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PortfolioSnapshot.capturedAt, order: .reverse) private var snapshots: [PortfolioSnapshot]
    @State private var snapshotToDelete: PortfolioSnapshot?

    private var confirmationPresented: Binding<Bool> {
        Binding(get: { snapshotToDelete != nil }, set: { if !$0 { snapshotToDelete = nil } })
    }

    var body: some View {
        List {
            if snapshots.isEmpty {
                ContentUnavailableView("No snapshots", systemImage: "clock",
                    description: Text("Portfolio snapshots will appear here as they are recorded."))
            } else {
                ForEach(snapshots) { snapshot in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(snapshot.capturedAt.formatted(date: .complete, time: .shortened))
                            .font(.subheadline.weight(.semibold))
                        HStack {
                            Text(snapshot.totalValue.formatted(.currency(code: "GBP")))
                                .font(.headline.monospacedDigit())
                            Spacer()
                            Text("Portfolio value").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .swipeActions {
                        Button(role: .destructive) { snapshotToDelete = snapshot } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) { snapshotToDelete = snapshot } label: {
                            Label("Delete snapshot", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("Manage snapshots")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this snapshot?", isPresented: confirmationPresented, titleVisibility: .visible) {
            Button("Delete snapshot", role: .destructive) {
                if let snapshotToDelete {
                    modelContext.delete(snapshotToDelete)
                    try? modelContext.save()
                }
                snapshotToDelete = nil
            }
            Button("Cancel", role: .cancel) { snapshotToDelete = nil }
        } message: {
            Text("This permanently deletes the selected snapshot. Other snapshots and portfolio data will not be affected.")
        }
    }
}

private struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var snapshots: [PortfolioSnapshot]
    @Query private var cashAccounts: [CashAccount]
    @AppStorage("portfolioAppearance") private var appearance = "dark"
    @AppStorage("portfolioTabOrder") private var tabOrderStorage = PortfolioTab.defaultOrder.joined(separator: "|")
    @AppStorage("portfolioAppLockEnabled") private var appLockEnabled = false
    @AppStorage("portfolioAlwaysStartInPrivacyMode") private var alwaysStartInPrivacyMode = false
    @AppStorage("portfolioUpdateRemindersEnabled") private var updateRemindersEnabled = false
    @AppStorage("portfolioUpdateFrequency") private var updateFrequency = "Weekly"
    @AppStorage("portfolioUpdateWeekday") private var updateWeekday = 2
    @AppStorage("portfolioUpdateMonthDay") private var updateMonthDay = 1
    @AppStorage("portfolioUpdateHour") private var updateHour = 9
    @AppStorage("portfolioUpdateMinute") private var updateMinute = 0
    @AppStorage("portfolioMaturityDayBefore") private var maturityDayBefore = true
    @AppStorage("portfolioMaturityOnDay") private var maturityOnDay = true
    @State private var editableTabOrder = PortfolioTab.defaultOrder
    @State private var showingDeleteConfirmation = false
    @State private var notificationPermissionGranted = true
    @State private var showingImport = false
    @State private var showingImportWarning = false
    @State private var exportDocument: PortfolioExportDocument?
    @State private var showingExport = false
    @State private var showingImportError = false

    private var privacySettingsSection: some View {
        Section("Privacy") {
            Toggle("Always open in privacy mode", isOn: $alwaysStartInPrivacyMode)
            Text("When enabled, portfolio values are hidden whenever the app is opened. Tap the net worth value and authenticate to reveal them for the current session.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var reminderTime: Binding<Date> {
        Binding(get: {
            Calendar.current.date(from: DateComponents(hour: updateHour, minute: updateMinute)) ?? .now
        }, set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            updateHour = parts.hour ?? 9
            updateMinute = parts.minute ?? 0
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }.pickerStyle(.segmented)
                }
                Section("Notifications") {
                    Toggle("Portfolio update reminders", isOn: $updateRemindersEnabled)
                    if updateRemindersEnabled {
                        Picker("Frequency", selection: $updateFrequency) {
                            Text("Daily").tag("Daily")
                            Text("Weekly").tag("Weekly")
                            Text("Monthly").tag("Monthly")
                        }
                        if updateFrequency == "Weekly" {
                            Picker("Day of the week", selection: $updateWeekday) {
                                ForEach(1...7, id: \.self) { day in
                                    Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
                                }
                            }
                        }
                        if updateFrequency == "Monthly" {
                            Picker("Day of the month", selection: $updateMonthDay) {
                                ForEach(1...28, id: \.self) { day in Text(String(day)).tag(day) }
                            }
                        }
                        DatePicker("Reminder time", selection: reminderTime, displayedComponents: .hourAndMinute)
                    }
                    Divider()
                    Text("Savings maturity reminders").font(.subheadline.weight(.medium))
                    Toggle("Day before maturity", isOn: $maturityDayBefore)
                    Toggle("On the maturity date", isOn: $maturityOnDay)
                    Text("Savings reminders are sent at 9:00 am for accounts with a maturity date.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !notificationPermissionGranted {
                        Text("Notifications are blocked. Allow them for Portfolio in iPhone Settings.")
                            .font(.footnote).foregroundStyle(.red)
                    }
                }
                privacySettingsSection
                Section("Security") {
                    Toggle("Require Face ID or passcode", isOn: $appLockEnabled)
                    Text("The app locks whenever it is closed or moved to the background. Your iPhone passcode is used if Face ID is unavailable.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Bottom navigation") {
                    HStack {
                        Image(systemName: PortfolioTab.overview.symbol).foregroundStyle(.secondary)
                        Text(PortfolioTab.overview.rawValue)
                        Spacer()
                        Text("Always shown").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(editableTabOrder.dropFirst()), id: \.self) { rawValue in
                        if let tab = PortfolioTab(rawValue: rawValue) {
                            HStack {
                                Image(systemName: tab.symbol).foregroundStyle(.secondary)
                                Text(tab.rawValue)
                                Spacer()
                                Button {
                                    editableTabOrder.removeAll { $0 == rawValue }
                                    tabOrderStorage = editableTabOrder.joined(separator: "|")
                                } label: {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .onMove(perform: moveSelectedTabs)
                    ForEach(PortfolioTab.allCases.filter { $0 != .overview && !editableTabOrder.contains($0.rawValue) }) { tab in
                        HStack {
                            Image(systemName: tab.symbol).foregroundStyle(.secondary)
                            Text(tab.rawValue)
                            Spacer()
                            Button {
                                if editableTabOrder.count < 6 {
                                    editableTabOrder.append(tab.rawValue)
                                    tabOrderStorage = editableTabOrder.joined(separator: "|")
                                }
                            } label: {
                                Image(systemName: "plus.circle").foregroundStyle(Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(editableTabOrder.count >= 6)
                        }
                    }
                    Text("\(editableTabOrder.count) of 6 sections selected. Drag selected sections to reorder them. Overview is fixed.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Portfolio data") {
                    Button("Export all data", systemImage: "square.and.arrow.up") { exportPortfolioData() }
                    Button("Import data", systemImage: "square.and.arrow.down") { showingImportWarning = true }
                    Text("Backups include all portfolio records and the complete snapshot history. Import replaces all existing portfolio data, including snapshots. Keychain keys and secrets are never included.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Portfolio history") {
                    LabeledContent("Saved snapshots", value: snapshots.count.formatted())
                    NavigationLink {
                        SnapshotManagementView()
                    } label: {
                        Label("Manage snapshots", systemImage: "list.bullet")
                    }
                    .disabled(snapshots.isEmpty)
                    Button("Delete snapshot history", role: .destructive) { showingDeleteConfirmation = true }
                        .disabled(snapshots.isEmpty)
                }
            }
            .fileExporter(isPresented: $showingExport, document: exportDocument, contentType: .json, defaultFilename: "Portfolio-Backup") { _ in }
            .fileImporter(isPresented: $showingImport, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in importPortfolioData(result) }
            .alert("Import failed", isPresented: $showingImportError) { Button("OK", role: .cancel) {} } message: { Text("The selected backup could not be imported. No existing data was changed.") }
            .alert("Replace all existing data?", isPresented: $showingImportWarning) {
                Button("Cancel", role: .cancel) { }
                Button("Continue", role: .destructive) { showingImport = true }
            } message: {
                Text("This will replace ALL existing data on this phone with the contents of the selected backup. This includes replacing your entire snapshot history: existing snapshots will be deleted and only snapshots in the backup will remain. Holdings, cash accounts, transactions, payments, assets, pensions and all other backed-up portfolio records will also be replaced. Export your current data first if you want to keep it.")
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                let stored = tabOrderStorage.split(separator: "|").compactMap { PortfolioTab(rawValue: String($0)) }
                editableTabOrder = Array(([.overview] + stored.filter { $0 != .overview }).prefix(6)).map(\.rawValue)
                if editableTabOrder.isEmpty { editableTabOrder = PortfolioTab.defaultOrder }
                Task { await refreshNotifications() }
            }
            .onChange(of: updateRemindersEnabled) { _, _ in Task { await refreshNotifications() } }
            .onChange(of: updateFrequency) { _, _ in scheduleUpdateIfEnabled() }
            .onChange(of: updateWeekday) { _, _ in scheduleUpdateIfEnabled() }
            .onChange(of: updateMonthDay) { _, _ in scheduleUpdateIfEnabled() }
            .onChange(of: updateHour) { _, _ in scheduleUpdateIfEnabled() }
            .onChange(of: updateMinute) { _, _ in scheduleUpdateIfEnabled() }
            .onChange(of: maturityDayBefore) { _, _ in Task { await refreshNotifications() } }
            .onChange(of: maturityOnDay) { _, _ in Task { await refreshNotifications() } }
            .confirmationDialog("Delete all snapshot history?", isPresented: $showingDeleteConfirmation, titleVisibility: .visible) {
                Button("Delete snapshot history", role: .destructive) {
                    for snapshot in snapshots { modelContext.delete(snapshot) }
                    try? modelContext.save()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This permanently deletes every saved snapshot. Your holdings and transactions will not be affected.")
            }
        }
    }

    private func moveSelectedTabs(from source: IndexSet, to destination: Int) {
        var movableTabs = Array(editableTabOrder.dropFirst())
        movableTabs.move(fromOffsets: source, toOffset: destination)
        editableTabOrder = [PortfolioTab.overview.rawValue] + movableTabs
        tabOrderStorage = editableTabOrder.joined(separator: "|")
    }

    private func exportPortfolioData() {
        do { exportDocument = PortfolioExportDocument(data: try PortfolioBackup.make(from: modelContext)); showingExport = true }
        catch { showingImportError = true }
    }
    private func importPortfolioData(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let accessed = url.startAccessingSecurityScopedResource(); defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            try PortfolioBackup.restore(data: Data(contentsOf: url), into: modelContext)
        } catch { showingImportError = true }
    }
    @MainActor
    private func refreshNotifications() async {
        notificationPermissionGranted = await PortfolioNotificationScheduler.requestPermission()
        if updateRemindersEnabled && notificationPermissionGranted {
            PortfolioNotificationScheduler.scheduleUpdateReminder(
                frequency: updateFrequency, weekday: updateWeekday, dayOfMonth: updateMonthDay,
                hour: updateHour, minute: updateMinute
            )
        } else {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [PortfolioNotificationScheduler.updateID])
        }
        PortfolioNotificationScheduler.scheduleMaturityReminders(
            accounts: cashAccounts, dayBefore: maturityDayBefore && notificationPermissionGranted,
            onDay: maturityOnDay && notificationPermissionGranted
        )
        if notificationPermissionGranted {
            PortfolioNotificationScheduler.schedulePromotionalRateReminders(accounts: cashAccounts)
        }
    }

    private func scheduleUpdateIfEnabled() {
        guard updateRemindersEnabled else { return }
        PortfolioNotificationScheduler.scheduleUpdateReminder(
            frequency: updateFrequency, weekday: updateWeekday, dayOfMonth: updateMonthDay,
            hour: updateHour, minute: updateMinute
        )
    }
}
private struct HoldingSectionView: View {
    let title: String
    let account: String
    let holdings: [Holding]
    let snapshots: [PortfolioSnapshot]
    let allowImport: Bool
    let accountType: String
    let isRefreshing: Bool
    let refreshAction: () async -> Void
    let onShowPension: () -> Void
    var cashISAAccounts: [CashAccount] = []
    @State private var showingAdd = false
    @State private var showingAddCashISA = false
    @State private var showingAddLifetimeHolding = false
    @State private var showingAddLifetimeCash = false
    @State private var showingImport = false
    @State private var showingDividendCalendar = false
    @State private var showingInterestPayments = false
    @AppStorage("portfolio.sort.holdings.stocksGIA") private var stocksGIASortRawValue = HoldingSort.name.rawValue
    @AppStorage("portfolio.sort.holdings.stocksISA") private var stocksISASortRawValue = HoldingSort.name.rawValue
    @AppStorage("portfolio.sort.holdings.crypto") private var cryptoSortRawValue = HoldingSort.name.rawValue
    @Query private var allDividends: [DividendPayment]
    @Query private var allInterestPayments: [CashInterestPayment]
    @Query(sort: \PortfolioTransaction.date, order: .reverse) private var allTransactions: [PortfolioTransaction]
    @Environment(\.portfolioNumbersHidden) private var numbersHidden

    private var sortRawValue: String {
        get {
            switch account {
            case "Stocks ISA": return stocksISASortRawValue
            case "Crypto": return cryptoSortRawValue
            default: return stocksGIASortRawValue
            }
        }
        nonmutating set {
            switch account {
            case "Stocks ISA": stocksISASortRawValue = newValue
            case "Crypto": cryptoSortRawValue = newValue
            default: stocksGIASortRawValue = newValue
            }
        }
    }
    private var sort: HoldingSort {
        get { HoldingSort(rawValue: sortRawValue) ?? .name }
        nonmutating set { sortRawValue = newValue.rawValue }
    }
    private var sortSelection: Binding<HoldingSort> {
        Binding(get: { sort }, set: { sort = $0 })
    }
    private var sectionDividends: [DividendPayment] {
        allDividends.filter { $0.accountType == accountType }
    }
    private var recentDividendTotal: Double {
        let cutoff = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .distantPast
        return sectionDividends.filter { $0.paymentDate >= cutoff }.reduce(0) { $0 + $1.amount }
    }
    private var allTimeDividendTotal: Double { sectionDividends.reduce(0) { $0 + $1.amount } }
    private var cashHoldingsForInterest: [Holding] {
        filtered.filter { $0.assetType == "Cash" }
    }
    private var cashAccountsForInterest: [CashAccount] {
        account == "Stocks ISA" ? cashISAAccounts : []
    }
    private var interestTargetNames: Set<String> {
        Set(cashHoldingsForInterest.map(\.name) + cashAccountsForInterest.map(\.name))
    }
    private var interestSectionKey: String { account == "Stocks ISA" ? "ISAs" : "Stocks" }
    private var interestGainedThisTaxYear: Double {
        let year = currentISATaxYearStartYear()
        let start = Calendar.current.date(from: DateComponents(year: year, month: 4, day: 6)) ?? .distantPast
        let end = Calendar.current.date(from: DateComponents(year: year + 1, month: 4, day: 6)) ?? .distantFuture
        let recorded = allInterestPayments
            .filter {
                $0.date >= start && $0.date < end && (
                    $0.sectionKey == interestSectionKey ||
                    ($0.sectionKey == nil && interestTargetNames.contains($0.accountName ?? ""))
                )
            }
            .reduce(0) { $0 + $1.amount }
        let expectedSources = accountType == "Stocks ISA"
            ? ["Trading212-ISA CSV", "Trading212-ISA API"]
            : ["Trading212 CSV", "Trading212 API"]
        let importedCashInterest = allTransactions
            .filter {
                $0.holdingSymbol.caseInsensitiveCompare("T212-CASH") == .orderedSame &&
                $0.type.caseInsensitiveCompare("Interest") == .orderedSame &&
                $0.date >= start && $0.date < end &&
                expectedSources.contains($0.importSource ?? "")
            }
            .reduce(0) { $0 + abs($1.cashAmount) }
        return recorded + importedCashInterest
    }
    private var filtered: [Holding] {
        if account == "Crypto" { return holdings.filter { $0.assetType == "Crypto" } }
        if account == "Stocks ISA" { return holdings.filter { ["Stocks ISA", "Lifetime ISA"].contains($0.accountType ?? "") && $0.assetType != "Crypto" } }
        return holdings.filter { !["Stocks ISA", "Lifetime ISA"].contains($0.accountType ?? "") && $0.assetType != "Crypto" }
    }
    private var groupedHoldings: [(key: String, value: [Holding])] {
        let groups = Dictionary(grouping: filtered) {
            let label = $0.platformName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return label.isEmpty ? "Unassigned" : label
        }
        return groups.keys.map { ($0, (groups[$0] ?? []).sorted { $0.marketValue > $1.marketValue }) }
    }
    private var sortedGroupedHoldings: [(key: String, value: [Holding])] {
        let groups = groupedHoldings
        guard groups.count > 1 else { return groups }
        switch sort {
        case .name:
            return groups.sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
        case .value:
            return groups.sorted { folderValue($0.value) > folderValue($1.value) }
        case .percentageGain:
            return groups.sorted { folderPercentage($0.value) > folderPercentage($1.value) }
        case .profit:
            return groups.sorted { folderProfit($0.value) > folderProfit($1.value) }
        }
    }
    private func folderValue(_ holdings: [Holding]) -> Double { holdings.reduce(0) { $0 + $1.marketValue } }
    private func folderProfit(_ holdings: [Holding]) -> Double { holdings.reduce(0) { $0 + $1.profitLoss } }
    private func folderPercentage(_ holdings: [Holding]) -> Double {
        let cost = holdings.reduce(0) { $0 + $1.costBasis }
        return cost > 0 ? folderProfit(holdings) / cost * 100 : 0
    }
    private var total: Double { filtered.reduce(0) { $0 + $1.marketValue } + (account == "Stocks ISA" ? cashISAAccounts.reduce(0) { $0 + $1.netBalance } : 0) }
    private var currentISATaxYearAllocations: (isa: Double, lifetime: Double) {
        let taxYear = currentISATaxYearStartYear()
        func allocation(for holding: Holding) -> Double {
            holding.isaAllowanceTaxYear == taxYear ? (holding.isaAllowanceAllocated ?? 0) : 0
        }
        let isaHoldings = holdings.filter { $0.accountType == "Stocks ISA" && $0.assetType != "Crypto" }
        let lifetimeHoldings = holdings.filter { $0.accountType == "Lifetime ISA" && $0.assetType != "Crypto" }
        let isaCash = cashISAAccounts.filter { $0.accountType == "Cash ISA" && $0.isaAllowanceTaxYear == taxYear }.reduce(0) { $0 + ($1.isaAllowanceAllocated ?? 0) }
        let lifetimeCash = cashISAAccounts.filter { $0.accountType == "Lifetime ISA" && $0.isaAllowanceTaxYear == taxYear }.reduce(0) { $0 + ($1.isaAllowanceAllocated ?? 0) }
        return (
            isa: isaHoldings.reduce(isaCash) { $0 + allocation(for: $1) },
            lifetime: lifetimeHoldings.reduce(lifetimeCash) { $0 + allocation(for: $1) }
        )
    }
    private var currentISAAllowanceAllocated: Double {
        currentISATaxYearAllocations.isa + currentISATaxYearAllocations.lifetime
    }
    private var historyValue: (PortfolioSnapshot) -> Double? {
        account == "Crypto" ? { $0.cryptoValue } : (account == "Stocks ISA" ? { $0.stocksISAValue } : { $0.stocksValue })
    }
    private var historyPoints: [PortfolioHistoryPoint] {
        snapshots.compactMap { snapshot in historyValue(snapshot).map { PortfolioHistoryPoint(date: snapshot.capturedAt, value: $0) } }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        PrivacyText(value: total.formatted(.currency(code: "GBP"))).font(.system(size: 30, weight: .bold, design: .rounded))
                        DailyChangeSummary(change: portfolioDailyChange(snapshots: snapshots, currentValue: total, historicalValue: historyValue))
                        PrivacyText(value: filtered.count == 1 ? "1 holding" : "\(filtered.count) holdings").font(.caption).foregroundStyle(.secondary)
                        if account == "Stocks ISA" && !numbersHidden {
                            let allocations = currentISATaxYearAllocations
                            let exceeded = currentISAAllowanceAllocated > 20_000.01
                            let taxYearEnd = currentISATaxYearStartYear() + 1
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Annual ISA allowance").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(currentISAAllowanceAllocated.formatted(.currency(code: "GBP")) + " / £20,000")
                                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                                GeometryReader { geometry in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.08))
                                        if exceeded {
                                            Capsule().fill(Color.red).frame(width: geometry.size.width)
                                        } else {
                                            HStack(spacing: 0) {
                                                Capsule().fill(Color(red: 0.12, green: 0.94, blue: 0.48))
                                                    .frame(width: geometry.size.width * min(max(allocations.isa / 20_000, 0), 1))
                                                Capsule().fill(Color.blue)
                                                    .frame(width: geometry.size.width * min(max(allocations.lifetime / 20_000, 0), 1))
                                                Spacer(minLength: 0)
                                            }
                                        }
                                    }
                                }
                                .frame(height: 10)
                                HStack {
                                    Text("£0")
                                    Spacer()
                                    Text("£20,000")
                                }
                                .font(.caption2).foregroundStyle(.secondary)
                                if allocations.isa > 0 || allocations.lifetime > 0 {
                                    HStack(spacing: 14) {
                                        HStack(spacing: 5) {
                                            Circle().fill(Color(red: 0.12, green: 0.94, blue: 0.48)).frame(width: 8, height: 8)
                                            Text("ISA").font(.caption)
                                        }
                                        HStack(spacing: 5) {
                                            Circle().fill(Color.blue).frame(width: 8, height: 8)
                                            Text("Lifetime ISA").font(.caption)
                                        }
                                    }
                                    .foregroundStyle(.secondary)
                                }
                                if exceeded {
                                    Text("Warning: ISA contributions exceed the £20,000 annual allowance by \((currentISAAllowanceAllocated - 20_000).formatted(.currency(code: "GBP"))).")
                                        .font(.caption).foregroundStyle(.red)
                                } else {
                                    HStack {
                                        Text("Remaining allowance")
                                        Spacer()
                                        Text(max(0, 20_000 - currentISAAllowanceAllocated).formatted(.currency(code: "GBP")))
                                            .fontWeight(.semibold).monospacedDigit()
                                    }
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                                Text("Tax year ends 5 April \(taxYearEnd).")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(.top, 8)
                        }
                        if account != "Crypto" {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    PrivacyText(value: interestGainedThisTaxYear.formatted(.currency(code: "GBP"))).font(.title3.weight(.semibold)).foregroundStyle(Color(red: 0.12, green: 0.94, blue: 0.48))
                                    Text("Interest gained this tax year").font(.caption2).foregroundStyle(.secondary)
                                }
                                if !numbersHidden {
                                    Button { showingInterestPayments = true } label: {
                                        Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(Color(red: 0.12, green: 0.94, blue: 0.48))
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Record cash interest payment")
                                }
                            }
                        }
                        if account != "Crypto" {
                            HStack(spacing: 16) {
                                VStack(alignment: .leading, spacing: 2) {
                                    PrivacyText(value: recentDividendTotal.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
                                    Text("Dividends · last 12 months").font(.caption2).foregroundStyle(.secondary)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    PrivacyText(value: allTimeDividendTotal.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
                                    Text("All-time dividends").font(.caption2).foregroundStyle(.secondary)
                                }
                                if !numbersHidden {
                                    Button { showingDividendCalendar = true } label: {
                                        Image(systemName: "calendar").font(.title3)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Open dividend calendar")
                                    .accessibilityHint("Shows upcoming ex-dividend and payment dates for held stocks")
                                }
                            }.padding(.top, 4)
                        }
                    }.padding(.vertical, 6)
                }
                Section {
                    PortfolioHistoryChart(title: "\(title) value over time", points: historyPoints, benchmarksEnabled: true)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                if groupedHoldings.count > 1 {
                    Section {
                        Picker(account == "Crypto" ? "Sort Exchange" : (account == "Stocks ISA" ? "Sort Account" : "Sort Brokerage"), selection: sortSelection) {
                            ForEach(HoldingSort.allCases) { option in Text(option.rawValue).tag(option) }
                        }
                    }
                }
                ForEach(sortedGroupedHoldings, id: \.key) { group in
                    Section {
                        NavigationLink {
                            BrokerageFolderView(name: group.key, holdings: group.value, itemNoun: account == "Crypto" ? "crypto asset" : "stock")
                        } label: {
                            BrokerageFolderRow(name: group.key, holdings: group.value, itemNoun: account == "Crypto" ? "crypto asset" : "stock")
                        }

                    }
                }
                if account == "Stocks ISA" {
                    ForEach(["Cash ISA", "Lifetime ISA"], id: \.self) { isaType in
                        let matchingAccounts = cashISAAccounts.filter { $0.accountType == isaType }
                        if !matchingAccounts.isEmpty {
                            Section(isaType == "Cash ISA" ? "Cash ISAs" : "Lifetime ISA · Cash") {
                                ForEach(matchingAccounts) { isaAccount in
                                    NavigationLink { CashAccountDetailView(account: isaAccount) } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(isaAccount.name).font(.subheadline.weight(.semibold))
                                                Text(isaType + (isaAccount.interestRate.map { " · " + String(format: "%.2f", $0) + "% AER" } ?? ""))
                                                    .font(.caption).foregroundStyle(.secondary)
                                                if let maturity = isaAccount.maturityDate { Text("Matures " + maturity.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.secondary) }
                                            }
                                            Spacer()
                                            PrivacyText(value: isaAccount.balance.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if filtered.isEmpty && cashISAAccounts.isEmpty {
                    Section {
                        ContentUnavailableView("No holdings yet", systemImage: account == "Crypto" ? "bitcoinsign.circle" : "chart.line.uptrend.xyaxis",
                            description: Text("Tap + to add your first holding."))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await refreshAction() }
                        } label: {
                            if isRefreshing { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.clockwise") }
                        }
                        .disabled(isRefreshing)
                        .accessibilityLabel("Refresh prices")
                    }
                }
                if allowImport && !numbersHidden {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showingImport = true } label: { Image(systemName: "square.and.arrow.down") }
                            .accessibilityLabel("Import account data")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if account == "Stocks ISA" {
                        Menu {
                            Button("Add stock or fund", systemImage: "chart.line.uptrend.xyaxis") { showingAdd = true }
                            Button("Add Lifetime ISA holding", systemImage: "chart.line.uptrend.xyaxis") { showingAddLifetimeHolding = true }
                            Button("Add Cash ISA", systemImage: "banknote") { showingAddCashISA = true }
                            Button("Add Lifetime ISA cash", systemImage: "banknote") { showingAddLifetimeCash = true }
                        } label: { Image(systemName: "plus") }
                    } else {
                        Button { showingAdd = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add holding")
                    }
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddHoldingView(defaultAccount: account == "Crypto" ? "Stocks GIA" : account, cryptoOnly: account == "Crypto")
            }
            .sheet(isPresented: $showingAddCashISA) { CashAccountFormView(defaultAccountType: "Cash ISA") }
            .sheet(isPresented: $showingAddLifetimeHolding) { AddHoldingView(defaultAccount: "Lifetime ISA") }
            .sheet(isPresented: $showingAddLifetimeCash) { CashAccountFormView(defaultAccountType: "Lifetime ISA") }
            .sheet(isPresented: $showingImport) { Trading212ImportView(accountType: accountType) }
            .sheet(isPresented: $showingDividendCalendar) {
                DividendCalendarView(holdings: filtered.filter { $0.assetType != "Managed funds" })
            }
            .sheet(isPresented: $showingInterestPayments) { CashInterestPaymentsView(sectionKey: interestSectionKey, accountNames: interestTargetNames) }
        }
    }
}
private enum PortfolioFolderIcon {
    static func symbol(for folderName: String) -> String {
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.contains("property") || name.contains("house") || name.contains("home") { return "house.fill" }
        if name.contains("vehicle") || name.contains("car") || name.contains("motorbike") { return "car.fill" }
        if name.contains("jewellery") || name.contains("jewelry") || name.contains("watch") { return "diamond.fill" }
        if name.contains("debt") || name.contains("loan") || name.contains("credit") || name.contains("overdraft") { return "creditcard.fill" }
        if name.contains("regular saver") || name.contains("regular saving") { return "calendar.badge.clock" }
        if name.contains("accessible saver") || name.contains("accessible saving") { return "wallet.pass.fill" }
        if name.contains("fixed saver") || name.contains("fixed saving") { return "lock.fill" }
        if name.contains("premium bond") { return "ticket.fill" }
        if name.contains("current account") || name.contains("cash") { return "banknote.fill" }
        if name.contains("other") || name.contains("miscellaneous") { return "shippingbox.fill" }
        return "folder.fill"
    }
}

private struct BrokerageFolderRow: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let name: String
    let holdings: [Holding]
    let itemNoun: String
    private var value: Double { holdings.reduce(0) { $0 + $1.marketValue } }
    private var profit: Double { holdings.reduce(0) { $0 + $1.profitLoss } }
    private var cost: Double { holdings.reduce(0) { $0 + $1.costBasis } }
    private var returnPercentage: Double { cost > 0 ? profit / cost * 100 : 0 }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: PortfolioFolderIcon.symbol(for: name)).font(.system(size: 27)).foregroundStyle(Color.accentColor)
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 4) {
                Text(numbersHidden ? "Hidden folder" : name).font(.subheadline.weight(.semibold))
                PrivacyText(value: holdings.count == 1 ? "1 \(itemNoun)" : "\(holdings.count) \(itemNoun == "stock" ? "stocks" : "crypto assets")").font(.caption).foregroundStyle(.secondary)
                Text("Overall profit / loss").font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                PrivacyText(value: value.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
                PrivacyText(value: profit.formatted(.currency(code: "GBP")))
                    .font(.caption.weight(.medium)).foregroundStyle(profit >= 0 ? .green : .red)
                PrivacyText(value: String(format: "%+.2f%%", returnPercentage))
                    .font(.caption2).foregroundStyle(profit >= 0 ? .green : .red)
            }
        }.padding(.vertical, 5)
    }
}

private struct BrokerageFolderView: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let name: String
    let holdings: [Holding]
    let itemNoun: String
    @State private var showingAdd = false
    private var totalValue: Double { holdings.reduce(0) { $0 + $1.marketValue } }
    private var totalProfit: Double { holdings.reduce(0) { $0 + $1.profitLoss } }
    private var totalCost: Double { holdings.reduce(0) { $0 + $1.costBasis } }
    private var returnPercentage: Double { totalCost > 0 ? totalProfit / totalCost * 100 : 0 }
    private var sortedHoldings: [Holding] { holdings.sorted { $0.marketValue > $1.marketValue } }
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    PrivacyText(value: totalValue.formatted(.currency(code: "GBP")))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    PrivacyText(value: holdings.count == 1 ? "1 \(itemNoun) · Total value" : "\(holdings.count) \(itemNoun == "stock" ? "stocks" : "crypto assets") · Total value").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        PrivacyText(value: totalProfit.formatted(.currency(code: "GBP")))
                        PrivacyText(value: String(format: "%+.2f%%", returnPercentage))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(totalProfit >= 0 ? .green : .red)
                    Text("Overall profit / loss").font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 6)
            }
            Section(itemNoun == "stock" ? "Stocks" : "Crypto assets") {
                ForEach(sortedHoldings) { holding in
                    NavigationLink { HoldingDetailView(holding: holding) } label: { HoldingRow(holding: holding) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(numbersHidden ? "Folder" : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !numbersHidden {
                    Button { showingAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add holding to \(name)")
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            AddHoldingView(defaultAccount: holdings.first?.accountType ?? "Stocks GIA", defaultPlatformName: name)
        }
    }
}


private struct PriceRefreshTimestamp: View {
    @AppStorage("portfolioLastPriceRefreshTimestamp") private var timestamp = 0.0

    var body: some View {
        if timestamp > 0 {
            Text("Updated \\(Date(timeIntervalSince1970: timestamp).formatted(date: .omitted, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityLabel("Last price refresh at \\(Date(timeIntervalSince1970: timestamp).formatted(date: .long, time: .shortened))")
        } else {
            Text("Not refreshed")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct PriceFreshnessOverview: View {
    let holdings: [Holding]
    @State private var showingRefreshErrors = false
    @State private var refreshErrorsDismissed = false

    private var marketHoldings: [Holding] {
        holdings.filter {
            !$0.isManualValuation && $0.assetType != "Cash" && $0.assetType != "Other" &&
            ($0.assetType != "Managed funds" || !$0.symbol.isEmpty)
        }
    }
    private var failedHoldings: [Holding] {
        marketHoldings.filter { $0.lastRefreshError != nil }
            .sorted { refreshLocation(for: $0).localizedCaseInsensitiveCompare(refreshLocation(for: $1)) == .orderedAscending }
    }
    private var staleCount: Int { marketHoldings.filter(\.isQuoteStale).count }
    private var failedCount: Int { failedHoldings.count }
    private var awaitingCount: Int { marketHoldings.filter { $0.freshnessReferenceDate == nil && $0.lastRefreshError == nil }.count }
    private var hasWarnings: Bool { staleCount > 0 || failedCount > 0 || awaitingCount > 0 }

    private func refreshLocation(for holding: Holding) -> String {
        let account: String
        switch holding.accountType ?? "" {
        case "Stocks GIA": account = "GIA"
        case "Stocks ISA": account = "ISA"
        case "Lifetime ISA": account = "LISA"
        case "Crypto": account = "Crypto"
        default: account = holding.accountType ?? "Portfolio"
        }
        let platform = holding.platformName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let location = if let platform, !platform.isEmpty { "\(account) (\(platform))" } else { account }
        return "\(location) → \(holding.symbol.isEmpty ? holding.name : holding.symbol)"
    }

    @ViewBuilder
    var body: some View {
        if hasWarnings {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Price data needs attention")
                            .font(.subheadline.weight(.semibold))
                        Text([
                            staleCount > 0 ? "\(staleCount) stale" : nil,
                            failedCount > 0 ? "\(failedCount) refresh failed" : nil,
                            awaitingCount > 0 ? "\(awaitingCount) awaiting first quote" : nil
                        ].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                if !failedHoldings.isEmpty && !refreshErrorsDismissed {
                    HStack(alignment: .top, spacing: 8) {
                        DisclosureGroup(isExpanded: $showingRefreshErrors) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(failedHoldings) { holding in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "exclamationmark.circle.fill")
                                            .foregroundStyle(.orange)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(refreshLocation(for: holding))
                                                .font(.subheadline.weight(.medium))
                                            Text(holding.lastRefreshError ?? "Price refresh failed")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                            .padding(.top, 8)
                        } label: {
                            Label("Stocks with refresh errors (\(failedHoldings.count))", systemImage: "list.bullet")
                                .font(.caption.weight(.semibold))
                        }
                        .tint(.secondary)
                        Button {
                            refreshErrorsDismissed = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss refresh errors")
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .portfolioGlass(cornerRadius: 16)
            .onChange(of: failedHoldings.map { $0.lastRefreshAttemptAt }) { _, _ in
                refreshErrorsDismissed = false
            }
        }
    }
}

private struct HoldingFreshnessLabel: View {
    let holding: Holding
    private var isManual: Bool { holding.isManualValuation }
    private var referenceDate: Date? { holding.freshnessReferenceDate }
    private var isStale: Bool { holding.isQuoteStale }
    private var statusText: String {
        if holding.assetType == "Cash" || holding.assetType == "Other" { return "Not market-priced" }
        if isManual { return "Manual valuation" }
        if holding.lastRefreshError != nil && referenceDate == nil { return "Price unavailable" }
        if isStale { return "Stale price" }
        guard let referenceDate else { return "Awaiting first quote" }
        return "Updated " + referenceDate.formatted(.relative(presentation: .named))
    }
    private var statusColor: Color {
        if isManual || holding.assetType == "Cash" || holding.assetType == "Other" { return .secondary }
        if isStale || (holding.lastRefreshError != nil && referenceDate == nil) { return .orange }
        return .secondary
    }
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isManual ? "pencil.circle" : (isStale ? "exclamationmark.circle.fill" : "clock"))
            Text(statusText)
            if holding.lastRefreshError != nil && referenceDate != nil { Text("· refresh failed") }
        }
        .font(.caption2).foregroundStyle(statusColor).lineLimit(1)
        .accessibilityLabel(statusText + (holding.lastRefreshError == nil ? "" : ". Last refresh failed."))
    }
}

private struct HoldingQuoteDetails: View {
    let holding: Holding
    var body: some View {
        LabeledContent("Price source", value: holding.quoteSource ?? (holding.manualValue != nil ? "Manual valuation" : "Not yet refreshed"))
        if let timestamp = holding.quoteTimestamp {
            LabeledContent("Quote timestamp", value: timestamp.formatted(date: .abbreviated, time: .shortened))
        } else if let retrieved = holding.quoteRetrievedAt {
            LabeledContent("Retrieved", value: retrieved.formatted(date: .abbreviated, time: .shortened))
        }
        if let attempted = holding.lastRefreshAttemptAt {
            LabeledContent("Last refresh attempt", value: attempted.formatted(date: .abbreviated, time: .shortened))
        }
        if let error = holding.lastRefreshError {
            LabeledContent("Refresh status") { Text(error).foregroundStyle(.orange).multilineTextAlignment(.trailing) }
        }
    }
}

private struct HoldingRow: View {
    let holding: Holding
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 11).fill(Color.accentColor.opacity(0.15))
                .frame(width: 42, height: 42)
                .overlay { Text(String(holding.symbol.prefix(2)).uppercased()).font(.caption.bold()).foregroundStyle(Color.accentColor) }
            VStack(alignment: .leading, spacing: 4) {
                Text(holding.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(holding.assetType == "Managed funds" ? "Managed fund" : "\(holding.symbol) · \(holding.assetType)").font(.caption).foregroundStyle(.secondary)
                HoldingFreshnessLabel(holding: holding)
                if holding.units > 0 { PrivacyText(value: "\(holding.units.formatted()) units").font(.caption2).foregroundStyle(.tertiary) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                PrivacyText(value: holding.marketValue.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
                PrivacyText(value: holding.profitLoss.formatted(.currency(code: "GBP")))
                    .font(.caption.weight(.medium)).foregroundStyle(holding.profitLoss >= 0 ? .green : .red)
                PrivacyText(value: String(format: "%.2f%%", holding.profitLossPercentage))
                    .font(.caption2).foregroundStyle(holding.profitLoss >= 0 ? .green : .red)
            }
        }.padding(.vertical, 5)
    }
}

private struct HoldingDetailView: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var showingEdit = false
    @State private var showingDividendForm = false
    @State private var showingInterestForm = false
    @State private var showingInterestHistory = false
    @State private var showingDividendHistory = false
    @State private var showingTransactionForm = false
    @State private var showingTransactions = false
    @State private var editingTransaction: PortfolioTransaction?
    @Query private var allDividends: [DividendPayment]
    @Query private var allInterestPayments: [CashInterestPayment]
    @Query(sort: \PortfolioTransaction.date, order: .reverse) private var allTransactions: [PortfolioTransaction]
    let holding: Holding
    private var transactions: [PortfolioTransaction] {
        allTransactions.filter { $0.holdingSymbol.caseInsensitiveCompare(holding.symbol) == .orderedSame }
    }
    private var dividends: [DividendPayment] {
        allDividends.filter { $0.holdingSymbol == holding.symbol && $0.accountType == (holding.accountType ?? "Stocks GIA") }
            .sorted { $0.paymentDate > $1.paymentDate }
    }
    private var totalDividends: Double { dividends.reduce(0) { $0 + $1.amount } }
    private var interestPayments: [CashInterestPayment] {
        let section = (holding.accountType == "Stocks ISA" || holding.accountType == "Lifetime ISA") ? "ISAs" : "Stocks"
        return allInterestPayments.filter { $0.accountName == holding.name && ($0.sectionKey == section || $0.sectionKey == nil) }.sorted { $0.date > $1.date }
    }
    private var importedInterestTransactions: [PortfolioTransaction] {
        guard holding.assetType == "Cash", holding.symbol.caseInsensitiveCompare("T212-CASH") == .orderedSame else { return [] }
        let sources = (holding.accountType == "Stocks ISA" || holding.accountType == "Lifetime ISA")
            ? ["Trading212-ISA CSV", "Trading212-ISA API"]
            : ["Trading212 CSV", "Trading212 API"]
        return allTransactions.filter { $0.holdingSymbol.caseInsensitiveCompare("T212-CASH") == .orderedSame && $0.type.caseInsensitiveCompare("Interest") == .orderedSame && sources.contains($0.importSource ?? "") }.sorted { $0.date > $1.date }
    }
    private var totalInterest: Double {
        interestPayments.reduce(0) { $0 + $1.amount } + importedInterestTransactions.reduce(0) { $0 + abs($1.cashAmount) }
    }
    private var currentYearISAAllocation: Double {
        let taxYear = currentISATaxYearStartYear()
        let manual = holding.isaAllowanceTaxYear == taxYear ? (holding.isaAllowanceAllocated ?? 0) : 0
        return manual
    }

    var body: some View {
        List {
            Section("Position") {
                LabeledContent("Market value") { PrivacyText(value: holding.marketValue.formatted(.currency(code: "GBP"))) }
                if holding.units > 0 { LabeledContent("Units") { PrivacyText(value: holding.units.formatted()) } }
                if holding.assetType != "Managed funds" || holding.units > 0 {
                    LabeledContent("Average buy price") { PrivacyText(value: holding.averageBuyPrice.formatted(.currency(code: "GBP"))) }
                    LabeledContent("Current price") { PrivacyText(value: holding.currentPrice.formatted(.currency(code: "GBP"))) }
                HoldingQuoteDetails(holding: holding)
                }
                LabeledContent("Cost basis") { PrivacyText(value: holding.costBasis.formatted(.currency(code: "GBP"))) }
                LabeledContent("Account", value: holding.assetType == "Crypto" ? "Crypto" : (holding.accountType ?? "Stocks GIA"))
                LabeledContent(holding.assetType == "Crypto" ? "Exchange / wallet" : "Brokerage") {
                    Text(numbersHidden ? "Hidden" : (holding.platformName?.isEmpty == false ? holding.platformName! : "Unassigned"))
                }
            }
            Section("Performance") {
                LabeledContent("Profit / loss") { PrivacyText(value: holding.profitLoss.formatted(.currency(code: "GBP"))) }
                LabeledContent("Return") { PrivacyText(value: holding.profitLossPercentage.formatted(.number.precision(.fractionLength(2))) + "%") }
            }
            if !numbersHidden && ["Stocks ISA", "Lifetime ISA"].contains(holding.accountType ?? "") {
                Section("ISA allowance") {
                    LabeledContent("Allocated this tax year", value: currentYearISAAllocation.formatted(.currency(code: "GBP")))
                    Button("Edit ISA allocation") { showingEdit = true }
                }
            }
            if !numbersHidden {
                Section {
                    Button {
                        showingTransactions = true
                    } label: {
                        HStack {
                            Label("Transaction history", systemImage: "list.bullet.rectangle")
                            Spacer()
                            Text("\(transactions.count)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if holding.assetType == "Cash" {
                Section {
                    DisclosureGroup(isExpanded: $showingInterestHistory) {
                        LabeledContent("Total interest gained") {
                            PrivacyText(value: totalInterest.formatted(.currency(code: "GBP")))
                        }
                        if !numbersHidden {
                            Button { showingInterestForm = true } label: {
                                Label("Record interest payment", systemImage: "plus.circle")
                            }
                        }
                        ForEach(importedInterestTransactions) { transaction in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(transaction.date.formatted(date: .abbreviated, time: .omitted))
                                    Text("Trading 212 cash interest").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                PrivacyText(value: abs(transaction.cashAmount).formatted(.currency(code: "GBP"))).fontWeight(.semibold)
                            }
                        }
                        ForEach(interestPayments) { payment in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(payment.date.formatted(date: .abbreviated, time: .omitted))
                                    Spacer()
                                    PrivacyText(value: payment.amount.formatted(.currency(code: "GBP"))).fontWeight(.semibold)
                                }
                                if !payment.notes.isEmpty {
                                    Text(payment.notes).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets { modelContext.delete(interestPayments[index]) }
                            try? modelContext.save()
                        }
                    } label: {
                        HStack {
                            Label("Interest payments", systemImage: "sterlingsign.circle")
                            Spacer()
                            Text("\(importedInterestTransactions.count + interestPayments.count)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if holding.assetType != "Crypto" {
                Section {
                    DisclosureGroup(isExpanded: $showingDividendHistory) {
                        LabeledContent("Total received") { PrivacyText(value: totalDividends.formatted(.currency(code: "GBP"))) }
                        if !numbersHidden {
                            Button { showingDividendForm = true } label: { Label("Record dividend", systemImage: "plus.circle") }
                        }
                        ForEach(dividends) { dividend in
                            HStack {
                                Text(dividend.paymentDate.formatted(date: .abbreviated, time: .omitted))
                                Spacer()
                                PrivacyText(value: dividend.amount.formatted(.currency(code: "GBP"))).fontWeight(.semibold)
                            }
                        }
                        .onDelete { offsets in for index in offsets { modelContext.delete(dividends[index]) } }
                    } label: {
                        HStack {
                            Label("Dividends", systemImage: "banknote")
                            Spacer()
                            Text("\(dividends.count)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                if !numbersHidden { Button("Edit holding") { showingEdit = true } }
                Button("Delete holding", role: .destructive) {
                    for transaction in transactions { modelContext.delete(transaction) }
                    modelContext.delete(holding)
                    dismiss()
                }
            }
        }
        .navigationTitle(holding.name).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingEdit) { AddHoldingView(holding: holding, cryptoOnly: holding.assetType == "Crypto") }
        .sheet(isPresented: $showingDividendForm) { DividendFormView(holding: holding) }
        .sheet(isPresented: $showingInterestForm) { CashInterestPaymentFormView(holding: holding) }
        .sheet(isPresented: $showingTransactions) { TransactionHistoryView(holding: holding) }
        .sheet(isPresented: $showingTransactionForm) { TransactionFormView(holding: holding, transaction: nil) }
        .sheet(item: $editingTransaction) { transaction in TransactionFormView(holding: holding, transaction: transaction) }
    }

    private func deleteTransactions(at offsets: IndexSet) {
        for index in offsets where transactions.indices.contains(index) {
            modelContext.delete(transactions[index])
        }
    }
}

private struct TransactionHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var showingAddTransaction = false
    @State private var editingTransaction: PortfolioTransaction?
    @Query(sort: \PortfolioTransaction.date, order: .reverse) private var allTransactions: [PortfolioTransaction]
    let holding: Holding
    private var transactions: [PortfolioTransaction] {
        allTransactions.filter { $0.holdingSymbol.caseInsensitiveCompare(holding.symbol) == .orderedSame }
    }
    var body: some View {
        NavigationStack {
            List {
                if transactions.isEmpty {
                    Text("No transactions recorded for this holding.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(transactions) { transaction in
                        Button { editingTransaction = transaction } label: {
                            TransactionHistoryRow(transaction: transaction)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for index in offsets where transactions.indices.contains(index) {
                            modelContext.delete(transactions[index])
                        }
                    }
                }
            }
            .navigationTitle("Transaction history")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { showingAddTransaction = true } label: { Label("Add", systemImage: "plus") }
                }
            }
        }
        .sheet(isPresented: $showingAddTransaction) { TransactionFormView(holding: holding, transaction: nil) }
        .sheet(item: $editingTransaction) { transaction in TransactionFormView(holding: holding, transaction: transaction) }
    }
}

private struct TransactionHistoryRow: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let transaction: PortfolioTransaction
    private var amount: Double {
        if transaction.type == "Buy" || transaction.type == "Sell" {
            return transaction.units * transaction.unitPrice
        }
        return transaction.cashAmount
    }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: transaction.type == "Buy" ? "arrow.down.left.circle" :
                    (transaction.type == "Sell" ? "arrow.up.right.circle" :
                    (transaction.type == "Dividend" ? "sterlingsign.circle" : "doc.text")))
                .font(.title3).foregroundStyle(transaction.type == "Buy" ? .green : (transaction.type == "Sell" ? .orange : .secondary))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(transaction.type).font(.subheadline.weight(.semibold))
                    if transaction.importSource != nil {
                        Text("Imported").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(transaction.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption).foregroundStyle(.secondary)
                if !transaction.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(transaction.notes)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(3)
                        .accessibilityLabel("Transaction note: \(transaction.notes)")
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                PrivacyText(value: amount.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
                if transaction.units > 0 {
                    PrivacyText(value: "\(transaction.units.formatted()) units")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if transaction.realisedProfitLoss != 0 {
                    PrivacyText(value: transaction.realisedProfitLoss.formatted(.currency(code: "GBP")))
                        .font(.caption2).foregroundStyle(transaction.realisedProfitLoss >= 0 ? .green : .red)
                }
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 3)
    }
}

private struct TransactionFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let holding: Holding
    let transaction: PortfolioTransaction?
    @State private var type: String
    @State private var date: Date
    @State private var units: String
    @State private var unitPrice: String
    @State private var fee: String
    @State private var cashAmount: String
    @State private var notes: String

    private let transactionTypes = ["Buy", "Sell", "Dividend", "Fee", "Interest", "Deposit", "Withdrawal", "Transfer", "Currency conversion", "Other"]
    private var isTrade: Bool { type == "Buy" || type == "Sell" }

    init(holding: Holding, transaction: PortfolioTransaction?) {
        self.holding = holding
        self.transaction = transaction
        _type = State(initialValue: transaction?.type ?? "Buy")
        _date = State(initialValue: transaction?.date ?? .now)
        _units = State(initialValue: transaction.map { String($0.units) } ?? "")
        _unitPrice = State(initialValue: transaction.map { String($0.unitPrice) } ?? "")
        _fee = State(initialValue: transaction.map { String($0.fee) } ?? "0")
        _cashAmount = State(initialValue: transaction.map { String($0.cashAmount) } ?? "")
        _notes = State(initialValue: transaction?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Transaction") {
                    Picker("Type", selection: $type) {
                        ForEach(transactionTypes, id: \.self) { Text($0).tag($0) }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    if isTrade {
                        TextField("Units", text: $units).keyboardType(.decimalPad)
                        TextField("Price per unit (£)", text: $unitPrice).keyboardType(.decimalPad)
                    } else {
                        TextField("Amount (£)", text: $cashAmount).keyboardType(.decimalPad)
                    }
                    TextField("Fee (£)", text: $fee).keyboardType(.decimalPad)
                }
                Section {
                    TextField("Reason for transaction (optional)", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                } footer: {
                    Text("Add context for why you made this transaction, such as regular DCA, reducing risk, or exiting a position.")
                }
                if isTrade {
                    let total = (Double(units) ?? 0) * (Double(unitPrice) ?? 0)
                    LabeledContent("Trade value", value: total.formatted(.currency(code: "GBP")))
                }
                if transaction?.importSource != nil {
                    Section {
                        Text("This transaction was imported from \(transaction?.importSource ?? "an external source"). You can edit or delete it here; a later import may recognise it as an existing record.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(transaction == nil ? "Add transaction" : "Edit transaction")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!isValid)
                }
            }
        }
    }

    private var isValid: Bool {
        let parsedFee = Double(fee) ?? -1
        guard parsedFee >= 0 else { return false }
        if isTrade {
            return (Double(units) ?? 0) > 0 && (Double(unitPrice) ?? 0) > 0
        }
        return (Double(cashAmount) ?? 0) > 0
    }

    private func save() {
        let parsedUnits = isTrade ? (Double(units) ?? 0) : 0
        let parsedPrice = isTrade ? (Double(unitPrice) ?? 0) : 0
        let parsedFee = Double(fee) ?? 0
        let parsedCash = isTrade ? 0 : (Double(cashAmount) ?? 0)
        let realised = type == "Sell" ? ((parsedPrice - holding.averageBuyPrice) * parsedUnits - parsedFee) : 0
        if let transaction {
            transaction.type = type
            transaction.date = date
            transaction.units = parsedUnits
            transaction.unitPrice = parsedPrice
            transaction.fee = parsedFee
            transaction.cashAmount = parsedCash
            transaction.realisedProfitLoss = realised
            transaction.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            transaction.holdingName = holding.name
            transaction.holdingSymbol = holding.symbol
        } else {
            modelContext.insert(PortfolioTransaction(
                holdingSymbol: holding.symbol, holdingName: holding.name, type: type,
                date: date, units: parsedUnits, unitPrice: parsedPrice, fee: parsedFee,
                cashAmount: parsedCash, realisedProfitLoss: realised,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        try? modelContext.save()
        dismiss()
    }
}

private struct DividendCalendarItem: Identifiable {
    let holdingName: String
    let symbol: String
    let date: Date
    let kind: String
    var id: String { "\(symbol)|\(kind)|\(Int(date.timeIntervalSince1970))" }
}

private struct DividendCalendarView: View {
    @Environment(\.dismiss) private var dismiss
    let holdings: [Holding]
    @State private var items: [DividendCalendarItem] = []
    @State private var isLoading = true
    @State private var failedSymbols: [String] = []
    @State private var displayedMonth = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var selectedDate = Calendar.current.startOfDay(for: .now)

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    private var monthDates: [Date] {
        guard let range = calendar.range(of: .day, in: .month, for: displayedMonth),
              let monthStart = calendar.dateInterval(of: .month, for: displayedMonth)?.start else { return [] }
        return range.compactMap { day in calendar.date(byAdding: .day, value: day - 1, to: monthStart) }
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let offset = max(0, min(symbols.count - 1, calendar.firstWeekday - 1))
        return Array(symbols[offset...] + symbols[..<offset])
    }

    private var leadingBlankDays: Int {
        guard let first = monthDates.first else { return 0 }
        return (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
    }

    private var selectedEvents: [DividendCalendarItem] {
        items.filter { calendar.isDate($0.date, inSameDayAs: selectedDate) }
            .sorted { $0.kind == "Ex-dividend" && $1.kind != "Ex-dividend" }
    }

    private func events(on date: Date) -> [DividendCalendarItem] {
        items.filter { calendar.isDate($0.date, inSameDayAs: date) }
    }

    private func moveMonth(by amount: Int) {
        guard let next = calendar.date(byAdding: .month, value: amount, to: displayedMonth) else { return }
        displayedMonth = next
        if !calendar.isDate(selectedDate, equalTo: next, toGranularity: .month) {
            selectedDate = calendar.startOfDay(for: next)
        }
    }

    private func dayBackground(for date: Date) -> Color {
        let dayEvents = events(on: date)
        let hasExDate = dayEvents.contains { $0.kind == "Ex-dividend" }
        let hasPayment = dayEvents.contains { $0.kind == "Payment" }
        if hasExDate { return Color.yellow.opacity(0.28) }
        if hasPayment { return Color.green.opacity(0.24) }
        return Color.clear
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if isLoading {
                        ProgressView("Checking Yahoo Finance…")
                            .frame(maxWidth: .infinity, minHeight: 220)
                    } else if items.isEmpty {
                        ContentUnavailableView(
                            "No upcoming dividend dates",
                            systemImage: "calendar",
                            description: Text(failedSymbols.isEmpty
                                ? "Yahoo Finance has not announced upcoming ex-dividend or payment dates for these holdings."
                                : "No dates were returned. Some Yahoo Finance calendar requests could not be completed.")
                        )
                        .frame(minHeight: 220)
                    } else {
                        VStack(spacing: 14) {
                            HStack {
                                Button { moveMonth(by: -1) } label: {
                                    Image(systemName: "chevron.left").font(.headline).frame(width: 40, height: 40)
                                }
                                .accessibilityLabel("Previous month")
                                Spacer()
                                Text(displayedMonth.formatted(.dateTime.month(.wide).year()))
                                    .font(.headline)
                                Spacer()
                                Button { moveMonth(by: 1) } label: {
                                    Image(systemName: "chevron.right").font(.headline).frame(width: 40, height: 40)
                                }
                                .accessibilityLabel("Next month")
                            }

                            LazyVGrid(columns: columns, spacing: 8) {
                                ForEach(0..<weekdaySymbols.count, id: \.self) { index in
                                    Text(weekdaySymbols[index])
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity)
                                }
                                ForEach(0..<leadingBlankDays, id: \.self) { _ in
                                    Color.clear.frame(height: 48)
                                }
                                ForEach(monthDates, id: \.self) { date in
                                    let dayEvents = events(on: date)
                                    let hasExDate = dayEvents.contains { $0.kind == "Ex-dividend" }
                                    let hasPayment = dayEvents.contains { $0.kind == "Payment" }
                                    let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
                                    Button {
                                        selectedDate = calendar.startOfDay(for: date)
                                    } label: {
                                        VStack(spacing: 2) {
                                            Text(date.formatted(.dateTime.day()))
                                                .font(.subheadline.weight(isSelected ? .bold : .medium))
                                            if hasPayment {
                                                Image(systemName: "sterlingsign.circle.fill")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(hasExDate ? .green : .green)
                                            } else if hasExDate {
                                                Circle().fill(Color.yellow).frame(width: 6, height: 6)
                                            } else {
                                                Color.clear.frame(height: 11)
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 48)
                                        .background(dayBackground(for: date), in: RoundedRectangle(cornerRadius: 10))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted) +
                                        (hasExDate ? ", ex-dividend" : "") +
                                        (hasPayment ? ", payment" : ""))
                                }
                            }

                            HStack(spacing: 16) {
                                Label("Ex-dividend", systemImage: "circle.fill")
                                    .foregroundStyle(.yellow)
                                Label("Payment", systemImage: "sterlingsign.circle.fill")
                                    .foregroundStyle(.green)
                            }
                            .font(.caption)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding()
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))

                        VStack(alignment: .leading, spacing: 12) {
                            Text(selectedDate.formatted(date: .complete, time: .omitted))
                                .font(.headline)
                            if selectedEvents.isEmpty {
                                Text("No dividend events on this date.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(selectedEvents) { event in
                                    HStack(spacing: 12) {
                                        Image(systemName: event.kind == "Payment" ? "sterlingsign.circle.fill" : "calendar")
                                            .font(.title3)
                                            .foregroundStyle(event.kind == "Payment" ? .green : .yellow)
                                            .frame(width: 28)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(event.holdingName).font(.subheadline.weight(.semibold))
                                            Text(event.symbol).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(event.kind)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(event.kind == "Payment" ? .green : .orange)
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                    }

                    if !failedSymbols.isEmpty {
                        Text("Dates unavailable for: " + failedSymbols.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .navigationTitle("Dividend Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { await loadDates() }
        }
    }

    @MainActor
    private func loadDates() async {
        guard isLoading else { return }
        let service = MarketPriceService()
        let uniqueHoldings = Dictionary(grouping: holdings, by: { $0.symbol.uppercased() })
            .compactMap { $0.value.first }
            .map { (symbol: $0.symbol, name: $0.name) }
        await withTaskGroup(of: (String, String, MarketPriceService.DividendDates?).self) { group in
            for holding in uniqueHoldings {
                group.addTask {
                    do {
                        let dates = try await service.dividendDates(for: holding.symbol)
                        return (holding.symbol, holding.name, dates)
                    } catch {
                        return (holding.symbol, holding.name, nil)
                    }
                }
            }
            for await (symbol, name, dates) in group {
                guard let dates else {
                    failedSymbols.append(symbol)
                    continue
                }
                let today = Calendar.current.startOfDay(for: .now)
                if let exDate = dates.exDividendDate, exDate >= today {
                    items.append(DividendCalendarItem(holdingName: name, symbol: symbol, date: exDate, kind: "Ex-dividend"))
                }
                if let paymentDate = dates.paymentDate, paymentDate >= today,
                   dates.exDividendDate == nil || paymentDate >= dates.exDividendDate! {
                    items.append(DividendCalendarItem(holdingName: name, symbol: symbol, date: paymentDate, kind: "Payment"))
                }
            }
        }
        items.sort { $0.date < $1.date }
        isLoading = false
    }
}

private struct DividendFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let holding: Holding
    @State private var date = Date.now
    @State private var amount = ""
    @State private var notes = ""
    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Payment date", selection: $date, displayedComponents: .date)
                TextField("Amount received (£)", text: $amount).keyboardType(.decimalPad)
                TextField("Notes (optional)", text: $notes)
            }
            .navigationTitle("Record dividend")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let value = Double(amount), value > 0 else { return }
                        modelContext.insert(DividendPayment(holdingSymbol: holding.symbol, holdingName: holding.name,
                            accountType: holding.accountType ?? "Stocks GIA", paymentDate: date, amount: value, notes: notes))
                        dismiss()
                    }.disabled((Double(amount) ?? 0) <= 0)
                }
            }
        }
    }
}

private struct AddHoldingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let holding: Holding?
    let cryptoOnly: Bool
    @State private var name: String
    @State private var symbol: String
    @State private var category: String
    @State private var account: String
    @State private var platformName: String
    @State private var units: String
    @State private var averagePrice: String
    @State private var currentPrice: String
    @State private var totalValue: String
    @State private var isaAllowanceAllocated: String
    @Query(sort: \PortfolioTransaction.date, order: .reverse) private var allTransactions: [PortfolioTransaction]
    @Query(sort: \Holding.name) private var allHoldings: [Holding]

    init(holding: Holding? = nil, defaultAccount: String = "Stocks GIA", cryptoOnly: Bool = false, defaultPlatformName: String = "") {
        self.holding = holding
        self.cryptoOnly = cryptoOnly
        _name = State(initialValue: holding?.name ?? "")
        _symbol = State(initialValue: holding?.symbol ?? "")
        _category = State(initialValue: holding?.assetType ?? (cryptoOnly ? "Crypto" : "Stocks"))
        _account = State(initialValue: holding?.accountType ?? defaultAccount)
        _platformName = State(initialValue: holding?.platformName ?? defaultPlatformName)
        _units = State(initialValue: holding?.manualValue != nil ? "" : (holding.map { String($0.units) } ?? ""))
        _averagePrice = State(initialValue: holding.map { String($0.averageBuyPrice) } ?? "")
        _currentPrice = State(initialValue: holding.map { String($0.currentPrice) } ?? "")
        _totalValue = State(initialValue: holding?.manualValue.map { String($0) } ?? "")
        _isaAllowanceAllocated = State(initialValue: holding?.isaAllowanceTaxYear == currentISATaxYearStartYear() ? (holding?.isaAllowanceAllocated.map { String($0) } ?? "") : "")
    }

    private var isManagedFund: Bool { !cryptoOnly && category == "Managed funds" }
    private var existingPlatformNames: [String] {
        var names = Set<String>()
        for candidate in allHoldings {
            guard candidate.assetType == (cryptoOnly ? "Crypto" : category) else { continue }
            if !cryptoOnly && candidate.accountType != account { continue }
            guard let rawPlatform = candidate.platformName else { continue }
            let platform = rawPlatform.trimmingCharacters(in: .whitespacesAndNewlines)
            if !platform.isEmpty { names.insert(platform) }
        }
        return names.sorted { left, right in
            left.localizedCaseInsensitiveCompare(right) == .orderedAscending
        }
    }
    private var usesTotalValue: Bool { isManagedFund && units.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var allocationValue: Double {
        if let holding { return holding.marketValue }
        if usesTotalValue { return Double(totalValue) ?? 0 }
        return (Double(units) ?? 0) * (Double(currentPrice) ?? Double(averagePrice) ?? 0)
    }
    private var currentYearTransactionAllocation: Double {
        guard let holding else { return 0 }
        let taxYear = currentISATaxYearStartYear()
        let start = Calendar.current.date(from: DateComponents(year: taxYear, month: 4, day: 6)) ?? .distantPast
        let end = Calendar.current.date(from: DateComponents(year: taxYear + 1, month: 4, day: 6)) ?? .distantFuture
        return allTransactions.filter { $0.holdingSymbol.caseInsensitiveCompare(holding.symbol) == .orderedSame && $0.date >= start && $0.date < end }
            .reduce(0.0) { total, transaction in
                if transaction.type == "Buy" { return total + transaction.grossValue + transaction.fee }
                if transaction.type == "Deposit" { return total + transaction.cashAmount }
                return total
            }
    }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (isManagedFund
            ? (usesTotalValue ? (Double(totalValue) ?? -1) >= 0 : (Double(units) ?? 0) > 0 && (Double(currentPrice) ?? -1) >= 0)
            : (!symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (Double(units) ?? 0) > 0 && (Double(averagePrice) ?? -1) >= 0 && (currentPrice.isEmpty || (Double(currentPrice) ?? -1) >= 0)))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Asset") {
                    TextField("Name", text: $name)
                    if !isManagedFund { TextField("Ticker / symbol", text: $symbol).textInputAutocapitalization(.characters) }
                    if cryptoOnly {
                        LabeledContent("Asset type", value: "Crypto")
                    } else {
                        Picker("Asset type", selection: $category) {
                            ForEach(["Stocks", "ETFs", "Index funds", "Managed funds"], id: \.self) { Text($0).tag($0) }
                        }
                        .onChange(of: category) { _, newValue in
                            if newValue == "Managed funds" { symbol = ""; currentPrice = ""; averagePrice = "" }
                        }
                        Picker("Account", selection: $account) {
                            Text("Stocks GIA").tag("Stocks GIA")
                            Text("Stocks ISA").tag("Stocks ISA")
                            Text("Lifetime ISA").tag("Lifetime ISA")
                        }
                    }
                    HStack(spacing: 10) {
                        TextField(cryptoOnly ? "Exchange / wallet" : "Brokerage", text: $platformName)
                            .textInputAutocapitalization(.words)
                        if !existingPlatformNames.isEmpty {
                            Menu {
                                ForEach(existingPlatformNames, id: \.self) { platform in
                                    Button(platform) { platformName = platform }
                                }
                            } label: {
                                Image(systemName: "list.bullet").foregroundStyle(.tint)
                            }
                            .accessibilityLabel("Choose existing brokerage or platform")
                        }
                    }
                }
                if !cryptoOnly && ["Stocks ISA", "Lifetime ISA"].contains(account) {
                    Section("ISA allowance") {
                        TextField("Amount allocated this tax year (£)", text: $isaAllowanceAllocated).keyboardType(.decimalPad)
                        Button("Allocate full current value") {
                            isaAllowanceAllocated = String(format: "%.2f", allocationValue)
                        }
                        Text("Current-year Buy and Deposit transactions are included automatically. The full-value option allocates the holding's current value.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Position · GBP") {
                    if isManagedFund {
                        TextField("Units (optional)", text: $units).keyboardType(.decimalPad)
                        if usesTotalValue {
                            TextField("Total value (£)", text: $totalValue).keyboardType(.decimalPad)
                            Text("Enter a total valuation when the fund is not tracked by units. No ticker or market lookup is required.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            TextField("Average buy price (£) · optional", text: $averagePrice).keyboardType(.decimalPad)
                            TextField("Current price per unit (£)", text: $currentPrice).keyboardType(.decimalPad)
                        }
                    } else {
                        TextField("Units", text: $units).keyboardType(.decimalPad)
                        TextField("Average buy price (£)", text: $averagePrice).keyboardType(.decimalPad)
                        TextField("Current price (£) · optional", text: $currentPrice).keyboardType(.decimalPad)
                        Text("Leave current price blank to fetch a supported market quote automatically.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .onAppear {
                if currentYearTransactionAllocation > 0 && (Double(isaAllowanceAllocated) ?? 0) < currentYearTransactionAllocation {
                    isaAllowanceAllocated = String(format: "%.2f", currentYearTransactionAllocation)
                }
            }
            .navigationTitle(holding == nil ? "Add holding" : "Edit holding")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
        }
    }

    private func save() {
        let managedTotal = usesTotalValue ? Double(totalValue) : nil
        let quantity = isManagedFund && usesTotalValue ? 0 : (Double(units) ?? 0)
        let price = isManagedFund && usesTotalValue ? 0 : (Double(currentPrice) ?? 0)
        let average = isManagedFund ? (Double(averagePrice) ?? price) : (Double(averagePrice) ?? 0)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSymbol = isManagedFund ? "" : symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cleanPlatform = platformName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : platformName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let holding {
            holding.name = cleanName
            holding.symbol = cleanSymbol
            holding.assetType = cryptoOnly ? "Crypto" : category
            holding.accountType = cryptoOnly ? nil : account
            holding.platformName = cleanPlatform
            holding.units = quantity
            holding.averageBuyPrice = managedTotal ?? average
            holding.currentPrice = managedTotal ?? price
            holding.manualValue = managedTotal
            if !cryptoOnly && ["Stocks ISA", "Lifetime ISA"].contains(account) {
                holding.isaAllowanceAllocated = max(0, Double(isaAllowanceAllocated) ?? 0)
                holding.isaAllowanceTaxYear = currentISATaxYearStartYear()
            } else {
                holding.isaAllowanceAllocated = nil
                holding.isaAllowanceTaxYear = nil
            }
            holding.updatedAt = .now
        } else {
            let newHolding = Holding(name: cleanName, symbol: cleanSymbol,
                assetType: cryptoOnly ? "Crypto" : category, units: quantity,
                averageBuyPrice: managedTotal ?? average, currentPrice: managedTotal ?? price,
                accountType: cryptoOnly ? nil : account, platformName: cleanPlatform)
            newHolding.manualValue = managedTotal
            if !cryptoOnly && ["Stocks ISA", "Lifetime ISA"].contains(account) {
                newHolding.isaAllowanceAllocated = max(0, Double(isaAllowanceAllocated) ?? 0)
                newHolding.isaAllowanceTaxYear = currentISATaxYearStartYear()
            }
            modelContext.insert(newHolding)
        }
        dismiss()
    }
}

private struct CashTabView: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    let accounts: [CashAccount]
    let snapshots: [PortfolioSnapshot]
    let onShowPension: () -> Void
    @State private var showingAdd = false
    @State private var showingInterestPayments = false
    @State private var showingPreviousYears = false
    @Query private var interestPayments: [CashInterestPayment]
    @AppStorage("portfolio.sort.cash.accounts") private var sortRawValue = CashSort.name.rawValue
    @AppStorage("portfolio.sort.cash.folders") private var folderSortRawValue = CashFolderSort.name.rawValue
    private var sort: CashSort {
        get { CashSort(rawValue: sortRawValue) ?? .name }
        nonmutating set { sortRawValue = newValue.rawValue }
    }
    private var folderSort: CashFolderSort {
        get { CashFolderSort(rawValue: folderSortRawValue) ?? .name }
        nonmutating set { folderSortRawValue = newValue.rawValue }
    }
    private var sortSelection: Binding<CashSort> {
        Binding(get: { sort }, set: { sort = $0 })
    }
    private var folderSortSelection: Binding<CashFolderSort> {
        Binding(get: { folderSort }, set: { folderSort = $0 })
    }
    private var total: Double { accounts.filter { !["Cash ISA", "Lifetime ISA"].contains($0.accountType) }.reduce(0) { $0 + $1.netBalance } }
    private var taxYearStart: Date {
        let calendar = Calendar.current
        let now = calendar.startOfDay(for: .now)
        let year = calendar.component(.year, from: now)
        let boundary = calendar.date(from: DateComponents(year: year, month: 4, day: 6))!
        return now >= boundary ? boundary : calendar.date(from: DateComponents(year: year - 1, month: 4, day: 6))!
    }
    private var taxYearEnd: Date {
        let calendar = Calendar.current
        let now = calendar.startOfDay(for: .now)
        let thisYear = calendar.component(.year, from: now)
        let aprilFifthThisYear = calendar.date(from: DateComponents(year: thisYear, month: 4, day: 5))!
        let endYear = now <= aprilFifthThisYear ? thisYear : thisYear + 1
        return calendar.date(from: DateComponents(year: endYear, month: 4, day: 5))!
    }
    private func projectionEnd(for account: CashAccount, through endDate: Date) -> Date {
        min(endDate, account.maturityDate ?? endDate)
    }
    private func projectedReturn(for account: CashAccount, through endDate: Date) -> Double {
        guard !account.isDebt, let rate = account.interestRate, rate > 0, account.balance > 0 else { return 0 }
        let calendar = Calendar.current
        let opened = calendar.startOfDay(for: account.openedDate ?? account.updatedAt)
        let end = calendar.startOfDay(for: projectionEnd(for: account, through: endDate))
        guard end > opened else { return 0 }
        let annualRate = rate / 100
        if account.accountType == "Regular savings" {
            let deposit = max(0, account.monthlyDeposit ?? 0)
            let count = max(0, account.numberOfDeposits ?? 0)
            let firstMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: opened))!
            var firstDeposit = firstMonth
            if firstDeposit < opened { firstDeposit = calendar.date(byAdding: .month, value: 1, to: firstDeposit)! }
            var interest = 0.0
            for index in 0..<count {
                guard let depositDate = calendar.date(byAdding: .month, value: index, to: firstDeposit), depositDate <= end else { break }
                let days = max(0, calendar.dateComponents([.day], from: depositDate, to: end).day ?? 0)
                interest += deposit * (pow(1 + annualRate, Double(days) / 365.0) - 1)
            }
            let currentMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: Date.now))!
            var futureDeposit = calendar.date(byAdding: .month, value: 1, to: currentMonth)!
            while futureDeposit <= end {
                let days = max(0, calendar.dateComponents([.day], from: futureDeposit, to: end).day ?? 0)
                interest += deposit * (pow(1 + annualRate, Double(days) / 365.0) - 1)
                futureDeposit = calendar.date(byAdding: .month, value: 1, to: futureDeposit)!
            }
            return interest
        }
        let days = max(0, calendar.dateComponents([.day], from: opened, to: end).day ?? 0)
        return account.balance * (pow(1 + annualRate, Double(days) / 365.0) - 1)
    }
    private func projectedPremiumBondsPrize(for account: CashAccount, through endDate: Date) -> Double {
        guard account.accountType == "Premium Bonds", let rate = account.interestRate, rate > 0, account.balance > 0 else { return 0 }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let end = min(endDate, account.maturityDate ?? endDate)
        guard end > today else { return 0 }
        let days = calendar.dateComponents([.day], from: today, to: end).day ?? 0
        return account.balance * (rate / 100) * Double(max(0, days)) / 365
    }
    private var recordedInterestThisTaxYear: Double {
        let accountNames = Set(accounts.map(\.name))
        return interestPayments.filter {
            $0.date >= taxYearStart &&
            $0.date < Calendar.current.date(byAdding: .day, value: 1, to: taxYearEnd)! &&
            ($0.sectionKey == "Cash" || ($0.sectionKey == nil && ($0.accountName == nil || accountNames.contains($0.accountName ?? ""))))
        }.reduce(0) { $0 + $1.amount }
    }
    private func projectedTaxYearInterest(for account: CashAccount) -> Double {
        guard !account.isDebt, account.accountType != "Premium Bonds", !["Cash ISA", "Lifetime ISA"].contains(account.accountType), let rate = account.interestRate, rate > 0, account.balance > 0 else { return 0 }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let end = calendar.startOfDay(for: taxYearEnd)
        if (account.interestCalculation ?? "Monthly") == "At maturity" {
            guard let maturity = account.maturityDate, maturity >= today, maturity <= end else { return 0 }
            return projectedReturn(for: account, through: maturity)
        }
        guard let paymentDate = account.interestPaymentDate else { return 0 }
        let day = calendar.component(.day, from: paymentDate)
        var month = calendar.date(from: calendar.dateComponents([.year, .month], from: today))!
        var total = 0.0
        for _ in 0..<13 {
            let days = calendar.range(of: .day, in: .month, for: month)!
            let payment = calendar.date(byAdding: .day, value: min(day, days.count) - 1, to: month)!
            if payment > today && payment <= end { total += account.balance * (pow(1 + rate / 100, 1.0 / 12.0) - 1) }
            month = calendar.date(byAdding: .month, value: 1, to: month)!
            if month > end { break }
        }
        return total
    }
    private var projectedInterest: Double {
        recordedInterestThisTaxYear + accounts.reduce(0) { $0 + projectedTaxYearInterest(for: $1) }
    }
    private var projectedPremiumBondsPrizes: Double {
        accounts.filter { !$0.isDebt && $0.accountType == "Premium Bonds" }
            .reduce(0) { $0 + projectedPremiumBondsPrize(for: $1, through: taxYearEnd) }
    }
    private var groupedAccounts: [(title: String, accounts: [CashAccount])] {
        let folders: [(String, [String])] = [
            ("Debt", ["Overdraft", "Loan", "Credit card"]),
            ("Regular savers", ["Regular savings"]),
            ("Accessible savers", ["Accessible savings"]),
            ("Fixed savers", ["Fixed savings"]),
            ("Premium Bonds", ["Premium Bonds"]),
            ("Current accounts", ["Current account"])
        ]
        let grouped = folders.compactMap { title, types -> (title: String, accounts: [CashAccount])? in
            let matches = accounts.filter { types.contains($0.accountType) && !["Cash ISA", "Lifetime ISA"].contains($0.accountType) }
            return matches.isEmpty ? nil : (title, matches)
        }
        let knownTypes = Set(folders.flatMap(\.1))
        let other = accounts.filter { !knownTypes.contains($0.accountType) && !["Cash ISA", "Lifetime ISA"].contains($0.accountType) }
        return grouped + (other.isEmpty ? [] : [("Other accounts", other)])
    }
    private func folderInterestRate(_ folder: (title: String, accounts: [CashAccount])) -> Double {
        let eligible = folder.accounts.filter { !$0.isDebt && ($0.interestRate ?? 0) > 0 && $0.balance > 0 }
        let balance = eligible.reduce(0) { $0 + $1.balance }
        return balance > 0 ? eligible.reduce(0) { $0 + $1.balance * ($1.interestRate ?? 0) } / balance : -Double.infinity
    }
    private var orderedGroupedAccounts: [(title: String, accounts: [CashAccount])] {
        switch folderSort {
        case .name:
            return groupedAccounts.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .value:
            return groupedAccounts.sorted { $0.accounts.reduce(0) { $0 + $1.netBalance } > $1.accounts.reduce(0) { $0 + $1.netBalance } }
        case .interestRate:
            return groupedAccounts.sorted { folderInterestRate($0) > folderInterestRate($1) }
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        PrivacyText(value: total.formatted(.currency(code: "GBP"))).font(.system(size: 30, weight: .bold, design: .rounded))
                        DailyChangeSummary(change: portfolioDailyChange(snapshots: snapshots, currentValue: total) { $0.cashValue })
                        Text("Net cash value (after debt)").font(.caption).foregroundStyle(.secondary)
                        Text("Estimated savings interest to \(taxYearEnd.formatted(date: .long, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary).padding(.top, 5)
                        HStack(spacing: 10) {
                            PrivacyText(value: projectedInterest.formatted(.currency(code: "GBP")))
                                .font(.title3.weight(.semibold)).foregroundStyle(Color(red: 0.12, green: 0.94, blue: 0.48))
                            if !numbersHidden {
                                Button { showingInterestPayments = true } label: { Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(Color(red: 0.12, green: 0.94, blue: 0.48)) }
                                    .buttonStyle(.borderless).accessibilityLabel("Record cash interest payment")
                            }
                        }
                        if projectedPremiumBondsPrizes > 0 {
                            PrivacyText(value: "Plus estimated Premium Bonds prize value: \(projectedPremiumBondsPrizes.formatted(.currency(code: "GBP")))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Rates are treated as AER and converted to an effective monthly rate. Monthly projects full monthly periods; At maturity projects through the maturity date. Regular-saver deposits are assumed to be made on the 1st of each month. Premium Bonds are shown separately as an expected prize estimate, not guaranteed interest. Debt is excluded.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
                Section {
                    PortfolioHistoryChart(title: "Cash value over time",
                        points: snapshots.compactMap { point in point.cashValue.map { PortfolioHistoryPoint(date: point.capturedAt, value: $0) } })
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if orderedGroupedAccounts.count > 1 {
                    Section {
                        Picker("Sort Accounts", selection: folderSortSelection) {
                            ForEach(CashFolderSort.allCases) { option in Text(option.rawValue).tag(option) }
                        }
                    }
                }
                ForEach(orderedGroupedAccounts, id: \.title) { folder in
                    Section {
                        NavigationLink {
                            CashAccountFolderView(
                                folder: folder,
                                sort: sortSelection,
                                taxYearEnd: taxYearEnd,
                                projectedReturn: { projectedReturn(for: $0, through: taxYearEnd) },
                                projectedPremiumBondsPrize: { projectedPremiumBondsPrize(for: $0, through: taxYearEnd) }
                            )
                        } label: {
                            CashFolderRow(folder: folder)
                        }
                    }
                }
                if accounts.isEmpty {
                    ContentUnavailableView("No cash accounts", systemImage: "banknote",
                        description: Text("Add bank accounts, savings and cash balances here."))
                }
            }
            .navigationTitle("Cash")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Previous years") { showingPreviousYears = true } }
                ToolbarItem(placement: .topBarTrailing) { Button { showingAdd = true } label: { Image(systemName: "plus") } }
            }
            .sheet(isPresented: $showingPreviousYears) { PreviousCashYearsView() }
            .sheet(isPresented: $showingAdd) { CashAccountFormView() }
            .sheet(isPresented: $showingInterestPayments) { CashInterestPaymentsView(sectionKey: "Cash", accountNames: Set(accounts.map(\.name))) }
        }
    }
}


private struct PreviousCashYearsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CashAccount.name) private var allAccounts: [CashAccount]
    @Query(sort: \CashInterestPayment.date, order: .reverse) private var allPayments: [CashInterestPayment]
    @State private var selectedYear: Int?
    @State private var showingAddAccount = false

    private func taxYearTitle(_ year: Int) -> String {
        "\(year)/\(String(format: "%02d", (year + 1) % 100))"
    }
    private var years: [Int] {
        // A tax-year tab exists only while at least one closed account is
        // archived against that year. Interest payments alone do not create tabs.
        Array(Set(allAccounts.filter { $0.isClosed }.compactMap(\.archivedTaxYear))).sorted(by: >)
    }
    private var yearAccounts: [CashAccount] {
        allAccounts.filter { $0.archivedTaxYear == selectedYear }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    private var yearPayments: [CashInterestPayment] {
        guard let selectedYear else { return [] }
        let start = Calendar.current.date(from: DateComponents(year: selectedYear, month: 4, day: 6))!
        let end = Calendar.current.date(from: DateComponents(year: selectedYear + 1, month: 4, day: 6))!
        return allPayments.filter { $0.date >= start && $0.date < end }
    }
    private var totalInterest: Double { yearPayments.reduce(0) { $0 + $1.amount } }

    var body: some View {
        NavigationStack {
            List {
                if years.isEmpty {
                    ContentUnavailableView("No previous tax years", systemImage: "calendar",
                        description: Text("Add a previous tax year to record savings accounts that have already matured or closed and the interest they earned."))
                } else {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(years, id: \.self) { year in
                                    Button {
                                        selectedYear = year
                                    } label: {
                                        Text(taxYearTitle(year))
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 14).padding(.vertical, 8)
                                            .background(selectedYear == year ? Color.accentColor : Color.secondary.opacity(0.14))
                                            .foregroundStyle(selectedYear == year ? Color.white : Color.primary)
                                            .clipShape(Capsule())
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.vertical, 4)
                        }
                    }
                    if let selectedYear, years.contains(selectedYear) {
                        Section("Interest received in \(taxYearTitle(selectedYear))") {
                            LabeledContent("Total recorded interest") {
                                PrivacyText(value: totalInterest.formatted(.currency(code: "GBP"))).fontWeight(.semibold)
                            }
                        }
                        Section("Closed savings accounts") {
                            if yearAccounts.isEmpty {
                                Text("No archived accounts for this tax year yet.")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(yearAccounts) { account in
                                NavigationLink {
                                    CashAccountDetailView(account: account)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(account.name)
                                        Text("\(account.accountType) · Closed")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Section("Interest payments") {
                            if yearPayments.isEmpty {
                                Text("No interest payments recorded for this tax year.")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(yearPayments) { payment in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(payment.accountName ?? "Savings interest")
                                        Text(payment.date.formatted(date: .abbreviated, time: .omitted))
                                            .font(.caption).foregroundStyle(.secondary)
                                        if !payment.notes.isEmpty { Text(payment.notes).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    PrivacyText(value: payment.amount.formatted(.currency(code: "GBP"))).fontWeight(.semibold)
                                }
                            }.onDelete { offsets in
                                for index in offsets { modelContext.delete(yearPayments[index]) }
                                try? modelContext.save()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Previous tax years")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Add previous tax year", systemImage: "calendar.badge.plus", action: addYear)
                        if selectedYear != nil {
                            Button("Add closed savings account", systemImage: "plus", action: { showingAddAccount = true })
                        }
                    } label: { Image(systemName: "plus") }
                }
            }
            .onAppear { if selectedYear == nil { selectedYear = years.first } }
            .onChange(of: years) { _, updated in if selectedYear == nil { selectedYear = updated.first } }
            .sheet(isPresented: $showingAddAccount) {
                if let selectedYear { PreviousSavingsAccountForm(year: selectedYear) }
            }
        }
    }

    private func addYear() {
        // Select a year for the new archived account without creating a tab.
        // The tab appears automatically once an account is saved for that year.
        selectedYear = (years.min() ?? Self.currentTaxYearStartYear()) - 1
    }
    private static func currentTaxYearStartYear() -> Int {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        let year = parts.year ?? 2026
        return (parts.month ?? 1) > 4 || ((parts.month ?? 1) == 4 && (parts.day ?? 1) >= 6) ? year : year - 1
    }
}

private struct PreviousSavingsAccountForm: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let year: Int
    @State private var name = ""
    @State private var accountType = "Fixed savings"
    @State private var closingBalance = ""
    @State private var interest = ""
    @State private var paymentDate: Date
    @State private var notes = ""
    private let types = ["Fixed savings", "Regular savings", "Accessible savings", "Cash ISA", "Lifetime ISA"]

    init(year: Int) {
        self.year = year
        _paymentDate = State(initialValue: Calendar.current.date(from: DateComponents(year: year + 1, month: 4, day: 5))!)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Closed account") {
                    TextField("Account name", text: $name)
                    Picker("Account type", selection: $accountType) {
                        ForEach(types, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Balance when closed (£)", text: $closingBalance).keyboardType(.decimalPad)
                    DatePicker("Closing date", selection: $paymentDate, displayedComponents: .date)
                }
                Section("Interest earned") {
                    TextField("Total interest (£)", text: $interest).keyboardType(.decimalPad)
                    Text("The interest will be recorded against the selected tax year using the payment date.")
                        .font(.footnote).foregroundStyle(.secondary)
                    TextField("Note (optional)", text: $notes, axis: .vertical).lineLimit(2...4)
                }
            }
            .navigationTitle("Add closed account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (Double(closingBalance) ?? -1) < 0 || (Double(interest) ?? -1) < 0)
                }
            }
        }
    }
    private func save() {
        guard let balance = Double(closingBalance), let amount = Double(interest), balance >= 0, amount >= 0 else { return }
        let account = CashAccount(name: name.trimmingCharacters(in: .whitespacesAndNewlines), balance: balance, accountType: accountType)
        account.isClosed = true
        account.archivedTaxYear = year
        account.updatedAt = paymentDate
        modelContext.insert(account)
        if amount > 0 {
            modelContext.insert(CashInterestPayment(date: paymentDate, amount: amount, notes: notes.trimmingCharacters(in: .whitespacesAndNewlines), accountName: account.name))
        }
        try? modelContext.save()
        dismiss()
    }
}

private struct CashFolderRow: View {
    let folder: (title: String, accounts: [CashAccount])
    private var total: Double { folder.accounts.reduce(0) { $0 + $1.netBalance } }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: PortfolioFolderIcon.symbol(for: folder.title))
                .font(.system(size: 27)).foregroundStyle(Color.accentColor)
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 4) {
                Text(folder.title).font(.subheadline.weight(.semibold))
                Text("\(folder.accounts.count) \(folder.accounts.count == 1 ? "account" : "accounts")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PrivacyText(value: total.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
        }.padding(.vertical, 5)
    }
}

private struct CashAccountFolderView: View {
    let folder: (title: String, accounts: [CashAccount])
    @Binding var sort: CashSort
    let taxYearEnd: Date
    let projectedReturn: (CashAccount) -> Double
    let projectedPremiumBondsPrize: (CashAccount) -> Double
    private var sortedAccounts: [CashAccount] {
        switch sort {
        case .name: return folder.accounts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .value: return folder.accounts.sorted { $0.netBalance > $1.netBalance }
        case .interestRate: return folder.accounts.sorted { ($0.interestRate ?? -Double.infinity) > ($1.interestRate ?? -Double.infinity) }
        }
    }
    var body: some View {
        List {
            Section {
                Picker("Sort Accounts", selection: $sort) {
                    ForEach(CashSort.allCases) { option in Text(option.rawValue).tag(option) }
                }
            }
            ForEach(sortedAccounts) { account in
                NavigationLink { CashAccountDetailView(account: account) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(account.name).font(.subheadline.weight(.semibold))
                            Text(account.accountType).font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                if !account.isDebt, let rate = account.interestRate { PrivacyText(value: String(format: "%.2f%% AER", rate)) }
                                if !account.isDebt, account.accountType != "Premium Bonds", account.accountType != "Current account", let maturity = account.maturityDate {
                                    Text("Matures \(maturity.formatted(date: .abbreviated, time: .omitted))")
                                }
                            }.font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            PrivacyText(value: account.netBalance.formatted(.currency(code: "GBP")))
                                .font(.subheadline.weight(.semibold)).foregroundStyle(account.isDebt ? .red : .primary)
                            if !account.isDebt, let rate = account.interestRate, rate > 0 {
                                PrivacyText(value: "\(account.accountType == "Premium Bonds" ? "Est. prizes:" : "Est. interest:") \((account.accountType == "Premium Bonds" ? projectedPremiumBondsPrize(account) : projectedReturn(account)).formatted(.currency(code: "GBP")))")
                                    .font(.caption2).foregroundStyle(Color(red: 0.35, green: 0.78, blue: 0.65))
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(folder.title)
    }
}

private struct CashInterestPaymentsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let sectionKey: String
    let accountNames: Set<String>
    @State private var showingAdd = false
    @State private var editingPayment: CashInterestPayment?
    @Query(sort: \CashInterestPayment.date, order: .reverse) private var allPayments: [CashInterestPayment]
    private var payments: [CashInterestPayment] {
        allPayments.filter {
            $0.sectionKey == sectionKey ||
            ($0.sectionKey == nil && (($0.accountName.map { accountNames.contains($0) } ?? false) || (sectionKey == "Cash" && $0.accountName == nil)))
        }
    }
    var body: some View {
        NavigationStack {
            List {
                if payments.isEmpty { ContentUnavailableView("No interest payments", systemImage: "sterlingsign.circle", description: Text("Record interest as it is paid.")) }
                ForEach(payments) { payment in
                    Button { editingPayment = payment } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(payment.date.formatted(date: .abbreviated, time: .omitted))
                                Spacer()
                                Text(payment.amount.formatted(.currency(code: "GBP"))).fontWeight(.semibold)
                            }
                            if !payment.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(payment.notes).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in for index in offsets where payments.indices.contains(index) { modelContext.delete(payments[index]) }; try? modelContext.save() }
            }
            .navigationTitle("Cash interest payments")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button { showingAdd = true } label: { Image(systemName: "plus") } }
            }
            .sheet(isPresented: $showingAdd) { CashInterestPaymentFormView(sectionKey: sectionKey) }
            .sheet(item: $editingPayment) { CashInterestPaymentFormView(payment: $0, sectionKey: sectionKey) }
        }
    }
}

private struct CashInterestPaymentFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let payment: CashInterestPayment?
    let account: CashAccount?
    let holding: Holding?
    let sectionKey: String
    @State private var transferredOut: Bool
    @State private var date: Date
    @State private var amount: String
    @State private var notes: String
    @State private var saveError: String?

    init(payment: CashInterestPayment? = nil, account: CashAccount? = nil, holding: Holding? = nil, sectionKey: String? = nil) {
        self.payment = payment
        self.account = account
        self.holding = holding
        self.sectionKey = payment?.sectionKey ?? sectionKey ?? (holding != nil ? ((holding?.accountType == "Stocks ISA" || holding?.accountType == "Lifetime ISA") ? "ISAs" : "Stocks") : ((account?.accountType == "Cash ISA" || account?.accountType == "Lifetime ISA") ? "ISAs" : "Cash"))
        _transferredOut = State(initialValue: payment?.transferredOut ?? false)
        _date = State(initialValue: payment?.date ?? .now)
        _amount = State(initialValue: payment.map { String($0.amount) } ?? "")
        _notes = State(initialValue: payment?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Interest details") {
                    DatePicker("Payment date", selection: $date, displayedComponents: .date)
                    TextField("Interest received (£)", text: $amount).keyboardType(.decimalPad)
                    if account != nil || holding != nil {
                        Toggle("Interest transferred out", isOn: $transferredOut)
                        Text("If off, the interest is added to this cash balance. If on, it is recorded for tax tracking but not added to the balance.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Note (optional)") {
                    TextField("Reason or details", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }
            }
            .navigationTitle(payment == nil ? "Record interest" : "Edit interest")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled((Double(amount) ?? 0) <= 0)
                }
            }
        }
        .alert("Could not save interest payment", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) { Button("OK", role: .cancel) { saveError = nil } } message: { Text(saveError ?? "Please try again.") }
    }

    private func save() {
        guard let value = Double(amount), value > 0 else { return }
        let cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if let payment {
            payment.date = date
            payment.amount = value
            payment.notes = cleanNotes
            if payment.sectionKey == nil { payment.sectionKey = sectionKey }
            payment.transferredOut = transferredOut
        } else {
            modelContext.insert(CashInterestPayment(date: date, amount: value, notes: cleanNotes, accountName: account?.name ?? holding?.name, sectionKey: sectionKey, transferredOut: transferredOut))
            if !transferredOut {
                if let account {
                    account.balance += value
                    account.updatedAt = .now
                } else if let holding {
                    // Brokerage cash positions use one unit per pound.
                    // Updating units keeps the balance compatible with later imports.
                    holding.units += value
                    holding.updatedAt = .now
                }
            }
        }
        do {
            try modelContext.save()
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
private struct PremiumBondPrizeFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let account: CashAccount
    @State private var month = Date.now
    @State private var actualPrize = ""
    @State private var reinvested = false
    private var expectedPrize: Double { account.balance * (account.interestRate ?? 0) / 100 / 12 }
    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Prize month", selection: $month, displayedComponents: .date)
                LabeledContent("Expected prize", value: expectedPrize.formatted(.currency(code: "GBP")))
                TextField("Actual winnings (£)", text: $actualPrize).keyboardType(.decimalPad)
                Picker("Prize handling", selection: $reinvested) {
                    Text("Paid out").tag(false)
                    Text("Reinvested").tag(true)
                }
                .pickerStyle(.segmented)
                if reinvested {
                    Text("The winnings will be added to this Premium Bonds balance.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Record prize winnings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let value = Double(actualPrize), value >= 0 else { return }
                        let parts = Calendar.current.dateComponents([.year, .month], from: month)
                        let monthStart = Calendar.current.date(from: parts)!
                        modelContext.insert(PremiumBondPrize(accountName: account.name, month: monthStart,
                            expectedPrize: expectedPrize, actualPrize: value, reinvested: reinvested))
                        if reinvested {
                            account.balance += value
                            account.updatedAt = .now
                        }
                        try? modelContext.save()
                        dismiss()
                    }.disabled((Double(actualPrize) ?? -1) < 0)
                }
            }
        }
    }
}

private struct CashAccountDetailView: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var showingEdit = false
    @State private var showingPrizeForm = false
    @State private var showingInterestForm = false
    @State private var showingInterestHistory = false
    @State private var showingDebtPayment = false
    @Query private var allPrizeRecords: [PremiumBondPrize]
    @Query(sort: \CashInterestPayment.date, order: .reverse) private var allInterestPayments: [CashInterestPayment]
    let account: CashAccount
    private var prizeRecords: [PremiumBondPrize] {
        allPrizeRecords.filter { $0.accountName == account.name }.sorted { $0.month > $1.month }
    }
    private var interestRecords: [CashInterestPayment] {
        allInterestPayments.filter { $0.accountName == account.name }
    }
    private var expectedMonthlyPrize: Double {
        account.balance * (account.interestRate ?? 0) / 100 / 12
    }
    var body: some View {
        List {
            Section("Account details") {
                LabeledContent("Type", value: account.accountType)
                LabeledContent(account.isDebt ? "Amount owed" : "Current balance") {
                    PrivacyText(value: account.netBalance.formatted(.currency(code: "GBP")))
                }
                if let rate = account.interestRate {
                    LabeledContent(account.accountType == "Premium Bonds" ? "Prize fund rate" : "Interest rate", value: rate.formatted(.number.precision(.fractionLength(2))) + (account.isDebt ? "% APR" : "%"))
                }
                if account.isDebt && (account.isPromotionalRate ?? false) {
                    LabeledContent("Promotional rate", value: "Yes")
                    if let expiry = account.promotionalRateExpiryDate {
                        LabeledContent("Promotional rate expires", value: expiry.formatted(date: .long, time: .omitted))
                    }
                }
                if !account.isDebt, account.accountType != "Premium Bonds", account.accountType != "Current account" {
                    LabeledContent("Interest calculation", value: account.interestCalculation ?? "Monthly")
                }
                if ["Fixed savings", "Regular savings"].contains(account.accountType) {
                    LabeledContent("Opened date", value: (account.openedDate ?? account.updatedAt).formatted(date: .long, time: .omitted))
                }
                if account.accountType == "Regular savings" {
                    if let deposit = account.monthlyDeposit { LabeledContent("Monthly deposit", value: deposit.formatted(.currency(code: "GBP"))) }
                    LabeledContent("Deposits made", value: String(account.numberOfDeposits ?? 0))
                }
                if account.accountType != "Premium Bonds", account.accountType != "Current account", let maturity = account.maturityDate {
                    LabeledContent("Maturity date", value: maturity.formatted(date: .long, time: .omitted))
                }
            }
            if account.isDebt {
                Section("Debt payment") {
                    Button { showingDebtPayment = true } label: {
                        Label("Make payment", systemImage: "creditcard")
                    }
                    Text("Record a payment to reduce the amount owed.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !account.isDebt && account.accountType != "Premium Bonds" {
                Section {
                    DisclosureGroup(isExpanded: $showingInterestHistory) {
                        if !numbersHidden {
                            Button { showingInterestForm = true } label: { Label("Record interest payment", systemImage: "plus.circle") }
                        }
                        if interestRecords.isEmpty {
                            Text("Record interest paid into this savings account. Payments are included in the cash interest total for the tax year containing their payment date.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(interestRecords) { payment in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(payment.date.formatted(date: .abbreviated, time: .omitted))
                                    Spacer()
                                    PrivacyText(value: payment.amount.formatted(.currency(code: "GBP"))).fontWeight(.semibold)
                                }
                                if !payment.notes.isEmpty { Text(payment.notes).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets { modelContext.delete(interestRecords[index]) }
                            try? modelContext.save()
                        }
                    } label: {
                        HStack {
                            Label("Interest payments", systemImage: "sterlingsign.circle")
                            Spacer()
                            Text("\(interestRecords.count)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if account.accountType == "Premium Bonds" {
                Section("Prize tracking") {
                    LabeledContent("Expected monthly prize") {
                        PrivacyText(value: expectedMonthlyPrize.formatted(.currency(code: "GBP")))
                    }
                    if !numbersHidden {
                        Button { showingPrizeForm = true } label: {
                            Label("Record monthly prize", systemImage: "plus.circle")
                        }
                    }
                    if prizeRecords.isEmpty {
                        Text("Record each month's winnings to compare actual prizes with the expected amount.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(prizeRecords) { record in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(record.month.formatted(.dateTime.month(.abbreviated).year()))
                                Spacer()
                                PrivacyText(value: record.actualPrize.formatted(.currency(code: "GBP"))).fontWeight(.semibold)
                            }
                            HStack {
                                PrivacyText(value: "Expected \(record.expectedPrize.formatted(.currency(code: "GBP")))")
                                Spacer()
                                Text(record.reinvested == true ? "Reinvested" : "Paid out")
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { modelContext.delete(prizeRecords[index]) }
                        try? modelContext.save()
                    }
                }
            }
            Section {
                if !numbersHidden {
                    Button("Edit account") { showingEdit = true }
                    Button("Delete account", role: .destructive) { modelContext.delete(account); dismiss() }
                }
            }
        }
        .navigationTitle(numbersHidden ? "Cash account" : account.name)
        .sheet(isPresented: $showingEdit) { CashAccountFormView(account: account) }
        .sheet(isPresented: $showingPrizeForm) { PremiumBondPrizeFormView(account: account) }
        .sheet(isPresented: $showingInterestForm) { CashInterestPaymentFormView(account: account) }
        .sheet(isPresented: $showingDebtPayment) { DebtPaymentFormView(account: account) }
    }
}

private struct DebtPaymentFormView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let account: CashAccount
    @State private var amount = ""
    private var paymentAmount: Double { Double(amount) ?? 0 }
    private var remainingBalance: Double { max(0, account.balance - paymentAmount) }
    var body: some View {
        NavigationStack {
            Form {
                Section("Payment details") {
                    LabeledContent("Amount owed", value: account.balance.formatted(.currency(code: "GBP")))
                    TextField("Payment amount (£)", text: $amount).keyboardType(.decimalPad)
                    LabeledContent("Remaining amount owed", value: remainingBalance.formatted(.currency(code: "GBP")))
                }
                Text("The payment will be deducted from the outstanding debt balance. The balance cannot go below zero.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Make debt payment")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save payment", action: save).disabled(paymentAmount <= 0 || paymentAmount > account.balance)
                }
            }
        }
    }
    private func save() {
        guard paymentAmount > 0, paymentAmount <= account.balance else { return }
        account.balance = max(0, account.balance - paymentAmount)
        account.updatedAt = .now
        try? modelContext.save()
        dismiss()
    }
}

private struct CashAccountFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allCashAccounts: [CashAccount]
    let account: CashAccount?
    @State private var name: String
    @State private var balance: String
    @State private var accountType: String
    @State private var interestRate: String
    @State private var hasMaturityDate: Bool
    @State private var maturityDate: Date
    @State private var interestCalculation: String
    @State private var monthlyDeposit: String
    @State private var openedDate: Date
    @State private var numberOfDeposits: String
    @State private var interestPaymentDate: Date
    @State private var isaAllowanceAllocated: String
    @State private var isPromotionalRate: Bool
    @State private var promotionalRateExpiryDate: Date
    @State private var promotionalRateReminderEnabled: Bool
    @State private var isClosed: Bool
    private let accountTypes = ["Accessible savings", "Fixed savings", "Regular savings", "Cash ISA", "Lifetime ISA", "Premium Bonds", "Current account", "Credit card", "Loan", "Overdraft"]

    init(account: CashAccount? = nil, defaultAccountType: String = "Accessible savings") {
        self.account = account
        _name = State(initialValue: account?.name ?? "")
        _balance = State(initialValue: account.map { String($0.balance) } ?? "")
        _accountType = State(initialValue: account?.accountType ?? defaultAccountType)
        _interestRate = State(initialValue: account?.interestRate.map { String($0) } ?? "")
        _hasMaturityDate = State(initialValue: account?.maturityDate != nil)
        _maturityDate = State(initialValue: account?.maturityDate ?? .now)
        _interestCalculation = State(initialValue: account?.interestCalculation ?? "Monthly")
        _monthlyDeposit = State(initialValue: account?.monthlyDeposit.map { String($0) } ?? "")
        _openedDate = State(initialValue: account?.openedDate ?? account?.updatedAt ?? .now)
        _numberOfDeposits = State(initialValue: account?.numberOfDeposits.map { String($0) } ?? "0")
        _interestPaymentDate = State(initialValue: account?.interestPaymentDate ?? .now)
        _isaAllowanceAllocated = State(initialValue: account?.isaAllowanceTaxYear == currentISATaxYearStartYear() ? (account?.isaAllowanceAllocated.map { String($0) } ?? "") : "")
        _isPromotionalRate = State(initialValue: account?.isPromotionalRate ?? false)
        _promotionalRateExpiryDate = State(initialValue: account?.promotionalRateExpiryDate ?? .now)
        _promotionalRateReminderEnabled = State(initialValue: account?.promotionalRateReminderEnabled ?? false)
        _isClosed = State(initialValue: account?.isClosed ?? false)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Cash account") {
                    TextField("Account name", text: $name)
                    Picker("Account type", selection: $accountType) {
                        ForEach(accountTypes, id: \.self) { Text($0).tag($0) }
                    }
                    .onChange(of: accountType) { _, newValue in
                        if ["Current account", "Premium Bonds", "Credit card", "Loan", "Overdraft"].contains(newValue) { hasMaturityDate = false }
                        if ["Credit card", "Loan", "Overdraft"].contains(newValue) { monthlyDeposit = "" }
                        if !["Credit card", "Loan", "Overdraft"].contains(newValue) {
                            isPromotionalRate = false
                            promotionalRateReminderEnabled = false
                        }
                    }
                    TextField(["Credit card", "Loan", "Overdraft"].contains(accountType) ? "Amount owed (£)" : "Balance (£)", text: $balance).keyboardType(.decimalPad)
                    if ["Credit card", "Loan", "Overdraft"].contains(accountType) {
                        TextField("Interest rate (% APR)", text: $interestRate).keyboardType(.decimalPad)
                        Toggle("Promotional interest rate", isOn: $isPromotionalRate)
                        if isPromotionalRate {
                            DatePicker("Promotional rate expires", selection: $promotionalRateExpiryDate, displayedComponents: .date)
                            Toggle("Remind me one month before", isOn: $promotionalRateReminderEnabled)
                            Text("The reminder is sent at 9:00 am, one calendar month before the expiry date.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if accountType != "Current account" {
                        TextField(accountType == "Premium Bonds" ? "Prize fund rate (%)" : "Interest rate (% AER)", text: $interestRate).keyboardType(.decimalPad)
                        if accountType != "Premium Bonds" {
                            Picker("Interest calculation", selection: $interestCalculation) {
                                Text("Monthly").tag("Monthly")
                                Text("At maturity").tag("At maturity")
                            }
                        }
                    }
                    if !["Premium Bonds", "Current account", "Credit card", "Loan", "Overdraft"].contains(accountType) && interestCalculation == "Monthly" {
                        DatePicker("Interest payment date", selection: $interestPaymentDate, displayedComponents: .date)
                        Text("The day of this date is used for monthly interest payments.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if ["Fixed savings", "Regular savings"].contains(accountType) {
                        DatePicker("Opened date", selection: $openedDate, displayedComponents: .date)
                    }
                    if accountType == "Regular savings" {
                        TextField("Monthly deposit (£)", text: $monthlyDeposit).keyboardType(.decimalPad)
                        TextField("Number of deposits made", text: $numberOfDeposits).keyboardType(.numberPad)
                        Text("Deposits are assumed to be made on the 1st of each month.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !["Premium Bonds", "Current account", "Credit card", "Loan", "Overdraft"].contains(accountType) {
                        Toggle("Has a maturity date", isOn: $hasMaturityDate)
                        if hasMaturityDate {
                            DatePicker("Maturity date", selection: $maturityDate, displayedComponents: .date)
                        }
                    }
                }
                if account != nil {
                    Section("Account status") {
                        Toggle("Account matured / closed", isOn: $isClosed)
                        Text("Closing the account removes it from active cash balances but keeps the account and its interest history in Previous tax years.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if ["Cash ISA", "Lifetime ISA"].contains(accountType) {
                    Section("ISA allowance") {
                        TextField("Amount allocated this tax year (£)", text: $isaAllowanceAllocated).keyboardType(.decimalPad)
                        Button("Allocate full current balance") {
                            isaAllowanceAllocated = String(format: "%.2f", Double(balance) ?? 0)
                        }
                        Text("Allocate the amount subscribed during this tax year, or use the full-balance shortcut if the entire balance was contributed this year.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(account == nil ? "Add cash account" : "Edit cash account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (Double(balance) ?? -1) < 0 || (!interestRate.isEmpty && (Double(interestRate) ?? -1) < 0) || (!monthlyDeposit.isEmpty && (Double(monthlyDeposit) ?? -1) < 0) || (accountType == "Regular savings" && (Int(numberOfDeposits) ?? -1) < 0) || (!isaAllowanceAllocated.isEmpty && (Double(isaAllowanceAllocated) ?? -1) < 0))
                }
            }
        }
    }
    private func save() {
        guard let amount = Double(balance) else { return }
        var accountsForReminders = allCashAccounts
        if let account {
            account.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            account.balance = amount
            account.accountType = accountType
            account.interestRate = accountType == "Current account" || interestRate.isEmpty ? nil : Double(interestRate)
            account.isPromotionalRate = account.isDebt ? isPromotionalRate : false
            account.promotionalRateExpiryDate = account.isDebt && isPromotionalRate ? promotionalRateExpiryDate : nil
            account.promotionalRateReminderEnabled = account.isDebt && isPromotionalRate ? promotionalRateReminderEnabled : false
            account.maturityDate = hasMaturityDate && !["Premium Bonds", "Current account", "Credit card", "Loan", "Overdraft"].contains(accountType) ? maturityDate : nil
            account.interestCalculation = interestCalculation
            account.interestPaymentDate = interestCalculation == "Monthly" ? interestPaymentDate : nil
            account.monthlyDeposit = accountType == "Regular savings" ? Double(monthlyDeposit) : nil
            account.openedDate = ["Fixed savings", "Regular savings"].contains(accountType) ? openedDate : nil
            account.numberOfDeposits = accountType == "Regular savings" ? Int(numberOfDeposits) : nil
            if ["Cash ISA", "Lifetime ISA"].contains(accountType) {
                account.isaAllowanceAllocated = max(0, Double(isaAllowanceAllocated) ?? 0)
                account.isaAllowanceTaxYear = currentISATaxYearStartYear()
            } else {
                account.isaAllowanceAllocated = nil
                account.isaAllowanceTaxYear = nil
            }
            account.isClosed = isClosed
            if isClosed {
                let closureDate = hasMaturityDate ? maturityDate : .now
                let parts = Calendar.current.dateComponents([.year, .month, .day], from: closureDate)
                let year = parts.year ?? Calendar.current.component(.year, from: .now)
                account.archivedTaxYear = (parts.month ?? 1) > 4 || ((parts.month ?? 1) == 4 && (parts.day ?? 1) >= 6) ? year : year - 1
            } else {
                account.archivedTaxYear = nil
            }
            account.updatedAt = .now
        } else {
            let newAccount = CashAccount(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                balance: amount, accountType: accountType,
                interestRate: accountType == "Current account" || interestRate.isEmpty ? nil : Double(interestRate),
                maturityDate: hasMaturityDate && !["Premium Bonds", "Current account", "Credit card", "Loan", "Overdraft"].contains(accountType) ? maturityDate : nil)
            newAccount.isPromotionalRate = newAccount.isDebt ? isPromotionalRate : false
            newAccount.promotionalRateExpiryDate = newAccount.isDebt && isPromotionalRate ? promotionalRateExpiryDate : nil
            newAccount.promotionalRateReminderEnabled = newAccount.isDebt && isPromotionalRate ? promotionalRateReminderEnabled : false
            newAccount.interestCalculation = interestCalculation
            newAccount.interestPaymentDate = interestCalculation == "Monthly" ? interestPaymentDate : nil
            newAccount.monthlyDeposit = accountType == "Regular savings" ? Double(monthlyDeposit) : nil
            newAccount.openedDate = ["Fixed savings", "Regular savings"].contains(accountType) ? openedDate : nil
            newAccount.numberOfDeposits = accountType == "Regular savings" ? Int(numberOfDeposits) : nil
            if ["Cash ISA", "Lifetime ISA"].contains(accountType) {
                newAccount.isaAllowanceAllocated = max(0, Double(isaAllowanceAllocated) ?? 0)
                newAccount.isaAllowanceTaxYear = currentISATaxYearStartYear()
            }
            modelContext.insert(newAccount)
            accountsForReminders.append(newAccount)
        }
        PortfolioNotificationScheduler.schedulePromotionalRateReminders(accounts: accountsForReminders)
        dismiss()
    }
}

private struct PropertyTabView: View {
    let properties: [PropertyAsset]
    let snapshots: [PortfolioSnapshot]
    let onShowPension: () -> Void
    @State private var showingAdd = false
    @AppStorage("portfolio.sort.property.assets") private var sortRawValue = PropertySort.value.rawValue
    @AppStorage("portfolio.sort.property.folders") private var folderSortRawValue = PropertySort.value.rawValue
    private var sort: PropertySort {
        get { PropertySort(rawValue: sortRawValue) ?? .value }
        nonmutating set { sortRawValue = newValue.rawValue }
    }
    private var folderSort: PropertySort {
        get { PropertySort(rawValue: folderSortRawValue) ?? .value }
        nonmutating set { folderSortRawValue = newValue.rawValue }
    }
    private var sortSelection: Binding<PropertySort> {
        Binding(get: { sort }, set: { sort = $0 })
    }
    private var folderSortSelection: Binding<PropertySort> {
        Binding(get: { folderSort }, set: { folderSort = $0 })
    }
    private let categories = ["Property", "Vehicle", "Jewellery", "Other"]
    private var totalValue: Double { properties.reduce(0) { $0 + $1.currentValue } }
    private var totalDebt: Double { properties.filter { ["Property", "Vehicle"].contains($0.category) }.reduce(0) { $0 + $1.mortgageBalance } }
    private var totalEquity: Double { properties.reduce(0) { $0 + $1.equity } }
    private var populatedCategories: [String] {
        categories.filter { category in properties.contains { $0.category == category } }
    }
    private var orderedCategories: [String] {
        switch folderSort {
        case .name: return populatedCategories.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        case .value:
            return populatedCategories.sorted { categoryTotal($0) > categoryTotal($1) }
        }
    }
    private func categoryTotal(_ category: String) -> Double {
        properties.filter { $0.category == category }.reduce(0) { $0 + $1.equity }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        PrivacyText(value: totalEquity.formatted(.currency(code: "GBP"))).font(.system(size: 30, weight: .bold, design: .rounded))
                        DailyChangeSummary(change: portfolioDailyChange(snapshots: snapshots, currentValue: totalEquity) { $0.propertyValue })
                        Text("Net property and valuables value").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            PrivacyText(value: "Asset value: \(totalValue.formatted(.currency(code: "GBP")))")
                            Spacer()
                            PrivacyText(value: "Property & vehicle debt: \(totalDebt.formatted(.currency(code: "GBP")))")
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
                Section {
                    PortfolioHistoryChart(title: "Property & valuables value over time",
                        points: snapshots.compactMap { point in point.propertyValue.map { PortfolioHistoryPoint(date: point.capturedAt, value: $0) } })
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if orderedCategories.count > 1 {
                    Section {
                        Picker("Sort Properties", selection: folderSortSelection) {
                            ForEach(PropertySort.allCases) { option in Text(option.rawValue).tag(option) }
                        }
                    }
                }
                ForEach(orderedCategories, id: \.self) { category in
                    let categoryAssets = properties.filter { $0.category == category }
                    Section {
                        NavigationLink {
                            PropertyCategoryFolderView(category: category, properties: categoryAssets, sort: sortSelection)
                        } label: {
                            PropertyFolderRow(category: category, properties: categoryAssets)
                        }
                    }
                }
            }
            .navigationTitle("Property")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button { showingAdd = true } label: { Image(systemName: "plus") } }
            }
            .sheet(isPresented: $showingAdd) { PropertyFormView() }
        }
    }
}

private struct PropertyFolderRow: View {
    let category: String
    let properties: [PropertyAsset]
    private var total: Double { properties.reduce(0) { $0 + $1.equity } }
    private var folderCountLabel: String {
        let count = properties.count
        switch category {
        case "Property": return count == 1 ? "1 property" : "\(count) properties"
        case "Vehicle": return count == 1 ? "1 vehicle" : "\(count) vehicles"
        case "Jewellery": return count == 1 ? "1 jewellery item" : "\(count) jewellery items"
        default: return count == 1 ? "1 other item" : "\(count) other items"
        }
    }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: PortfolioFolderIcon.symbol(for: category))
                .font(.system(size: 27)).foregroundStyle(Color.accentColor)
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 4) {
                Text(category).font(.subheadline.weight(.semibold))
                Text(folderCountLabel)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PrivacyText(value: total.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
        }.padding(.vertical, 5)
    }
}

private struct PropertyCategoryFolderView: View {
    let category: String
    let properties: [PropertyAsset]
    @Binding var sort: PropertySort
    private var sorted: [PropertyAsset] {
        switch sort {
        case .name: return properties.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .value: return properties.sorted { $0.equity > $1.equity }
        }
    }
    var body: some View {
        List {
            Section {
                Picker("Sort Assets", selection: $sort) {
                    ForEach(PropertySort.allCases) { option in Text(option.rawValue).tag(option) }
                }
            }
            if sorted.isEmpty {
                ContentUnavailableView("No \(category.lowercased()) assets", systemImage: "folder",
                    description: Text("Tap + on the Property screen to add an asset to this folder."))
            }
            ForEach(sorted) { property in
                NavigationLink { PropertyDetailView(property: property) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(property.name).font(.subheadline.weight(.semibold))
                            Spacer()
                            PrivacyText(value: property.equity.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.semibold))
                        }
                        PrivacyText(value: ["Property", "Vehicle"].contains(property.category)
                            ? "\(property.category) · Value \(property.currentValue.formatted(.currency(code: "GBP"))) · Debt \(property.mortgageBalance.formatted(.currency(code: "GBP")))"
                            : "\(property.category) · Asset value")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
            }
        }
        .navigationTitle(category)
    }
}

private struct PropertyDetailView: View {
    @Environment(\.portfolioNumbersHidden) private var numbersHidden
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allPayments: [AssetPayment]
    @State private var showingEdit = false
    @State private var showingAddPayment = false
    let property: PropertyAsset
    var body: some View {
        List {
            Section("Valuation") {
                LabeledContent("Category", value: property.category)
                LabeledContent("Current value") { PrivacyText(value: property.currentValue.formatted(.currency(code: "GBP"))) }
                if ["Property", "Vehicle"].contains(property.category) {
                    LabeledContent(property.category == "Property" ? "Outstanding mortgage" : "Outstanding vehicle finance") {
                        PrivacyText(value: property.mortgageBalance.formatted(.currency(code: "GBP")))
                    }
                    LabeledContent("Net equity") { PrivacyText(value: property.equity.formatted(.currency(code: "GBP"))) }
                }
            }
            if property.category == "Property" {
                Section("Mortgage overview") {
                    LabeledContent("Remaining mortgage") {
                        PrivacyText(value: property.mortgageBalance.formatted(.currency(code: "GBP")))
                            .font(.title3.weight(.semibold))
                    }
                    LabeledContent("Mortgage payments") {
                        PrivacyText(value: totalMortgagePayments.formatted(.currency(code: "GBP")))
                    }
                    LabeledContent("Mortgage interest") {
                        PrivacyText(value: totalMortgageInterest.formatted(.currency(code: "GBP")))
                    }
                }
            }
            if !numbersHidden && ["Property", "Vehicle"].contains(property.category) {
                Section(property.category == "Property" ? "Payment history" : "Vehicle payment history") {
                    Button { showingAddPayment = true } label: {
                        Label(property.category == "Property" ? "Add payment" : "Add vehicle payment", systemImage: "plus")
                    }
                    if assetPayments.isEmpty {
                        Text("No payments recorded yet.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(assetPayments) { payment in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(payment.date.formatted(date: .abbreviated, time: .omitted))
                                    Text(payment.paymentType).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                PrivacyText(value: payment.amount.formatted(.currency(code: "GBP"))).font(.subheadline.weight(.medium))
                            }
                        }
                        .onDelete(perform: deletePayments)
                    }
                }
            }
            Section {
                if !numbersHidden { Button("Edit property") { showingEdit = true } }
                Button("Delete property", role: .destructive) {
                    for payment in assetPayments { modelContext.delete(payment) }
                    modelContext.delete(property)
                    dismiss()
                }
            }
        }
        .navigationTitle(property.name)
        .sheet(isPresented: $showingEdit) { PropertyFormView(property: property) }
        .sheet(isPresented: $showingAddPayment) { AssetPaymentFormView(property: property) }
    }

    private var assetPayments: [AssetPayment] {
        allPayments.filter { $0.assetID == property.assetID }.sorted { $0.date > $1.date }
    }

    private var totalMortgagePayments: Double {
        assetPayments.filter { $0.paymentType == "Mortgage payment" }.reduce(0) { $0 + $1.amount }
    }

    private var totalMortgageInterest: Double {
        assetPayments.filter { $0.paymentType == "Mortgage interest" }.reduce(0) { $0 + $1.amount }
    }

    private func deletePayments(at offsets: IndexSet) {
        for index in offsets where assetPayments.indices.contains(index) {
            let payment = assetPayments[index]
            if let adjustment = payment.balanceAdjustment {
                property.mortgageBalance = max(0, property.mortgageBalance - adjustment)
                property.updatedAt = .now
            }
            modelContext.delete(payment)
        }
    }
}

private struct PropertyFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let property: PropertyAsset?
    @State private var name: String
    @State private var category: String
    @State private var value: String
    @State private var mortgage: String
    private let categories = ["Property", "Vehicle", "Jewellery", "Other"]
    init(property: PropertyAsset? = nil) {
        self.property = property
        _name = State(initialValue: property?.name ?? "")
        _category = State(initialValue: property?.category ?? "Property")
        _value = State(initialValue: property.map { String($0.currentValue) } ?? "")
        _mortgage = State(initialValue: property.map { String($0.mortgageBalance) } ?? "0")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Asset") {
                    TextField("Name", text: $name)
                    Picker("Category", selection: $category) {
                        ForEach(categories, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Current value (£)", text: $value).keyboardType(.decimalPad)
                    if ["Property", "Vehicle"].contains(category) {
                        TextField(category == "Property" ? "Outstanding mortgage (£)" : "Outstanding vehicle finance / debt (£)", text: $mortgage)
                            .keyboardType(.decimalPad)
                    }
                }
                Section("Portfolio contribution") {
                    let contribution = (Double(value) ?? 0) - (["Property", "Vehicle"].contains(category) ? (Double(mortgage) ?? 0) : 0)
                    LabeledContent(["Property", "Vehicle"].contains(category) ? "Net equity" : "Asset value",
                                   value: contribution.formatted(.currency(code: "GBP")))
                    Text(category == "Property"
                         ? "Only net property equity is included in the overall portfolio value. Mortgage payments reduce the outstanding balance, while mortgage interest increases it automatically."
                         : (category == "Vehicle"
                            ? "Vehicle finance is deducted from the vehicle value. Recorded payments do not automatically change the outstanding finance balance."
                            : "Jewellery and other valuables contribute their full current value."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(property == nil ? "Add \(category.lowercased())" : "Edit \(category.lowercased())")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty ||
                                  (Double(value) ?? -1) < 0 || (["Property", "Vehicle"].contains(category) && (Double(mortgage) ?? -1) < 0))
                }
            }
        }
    }
    private func save() {
        guard let marketValue = Double(value), let debt = Double(mortgage) else { return }
        if let property {
            property.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            property.category = category
            property.currentValue = marketValue
            property.mortgageBalance = ["Property", "Vehicle"].contains(category) ? debt : 0
            property.updatedAt = .now
        } else {
            modelContext.insert(PropertyAsset(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                              currentValue: marketValue,
                                              mortgageBalance: ["Property", "Vehicle"].contains(category) ? debt : 0,
                                              category: category))
        }
        dismiss()
    }
}

private struct AssetPaymentFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let property: PropertyAsset
    @State private var date = Date.now
    @State private var amount = ""
    @State private var paymentType = "Mortgage payment"

    private var availablePaymentTypes: [String] {
        property.category == "Property"
            ? ["Mortgage payment", "Mortgage interest", "Maintenance payment", "Rental income"]
            : ["Vehicle payment"]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Payment details") {
                    if property.category == "Property" {
                        Picker("Payment type", selection: $paymentType) {
                            ForEach(availablePaymentTypes, id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        LabeledContent("Payment type", value: "Vehicle payment")
                    }
                    DatePicker("Payment date", selection: $date, displayedComponents: .date)
                    TextField("Amount (£)", text: $amount).keyboardType(.decimalPad)
                }
                if property.category == "Property" {
                    Text(paymentType == "Mortgage payment"
                         ? "This reduces the outstanding mortgage balance."
                         : (paymentType == "Mortgage interest"
                            ? "This increases the outstanding mortgage balance."
                            : "This is recorded in the payment history and does not change the mortgage balance."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("This records the vehicle payment in the history.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Add payment")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled((Double(amount) ?? 0) <= 0)
                }
            }
        }
    }

    private func save() {
        guard let value = Double(amount), value > 0 else { return }
        var balanceAdjustment: Double? = nil
        if property.category == "Property" {
            switch paymentType {
            case "Mortgage payment":
                balanceAdjustment = -min(value, max(0, property.mortgageBalance))
            case "Mortgage interest":
                balanceAdjustment = value
            default:
                break
            }
        }
        if let balanceAdjustment {
            property.mortgageBalance = max(0, property.mortgageBalance + balanceAdjustment)
            property.updatedAt = .now
        }
        modelContext.insert(AssetPayment(assetID: property.assetID, paymentType: paymentType,
                                         date: date, amount: value, balanceAdjustment: balanceAdjustment))
        dismiss()
    }
}
