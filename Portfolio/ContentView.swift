import SwiftUI
import SwiftData
import Charts

private enum PerformanceRange: String, CaseIterable, Identifiable {
    case oneDay = "1D"
    case oneWeek = "1W"
    case oneMonth = "1M"
    case threeMonths = "3M"
    case sixMonths = "6M"
    case yearToDate = "YTD"
    case oneYear = "1Y"
    case allTime = "All"

    var id: String { rawValue }

    func startDate(from now: Date = .now, calendar: Calendar = .current) -> Date? {
        switch self {
        case .oneDay: return calendar.date(byAdding: .day, value: -1, to: now)
        case .oneWeek: return calendar.date(byAdding: .day, value: -7, to: now)
        case .oneMonth: return calendar.date(byAdding: .month, value: -1, to: now)
        case .threeMonths: return calendar.date(byAdding: .month, value: -3, to: now)
        case .sixMonths: return calendar.date(byAdding: .month, value: -6, to: now)
        case .yearToDate:
            let components = calendar.dateComponents([.year], from: now)
            return calendar.date(from: DateComponents(year: components.year, month: 1, day: 1))
        case .oneYear: return calendar.date(byAdding: .year, value: -1, to: now)
        case .allTime: return nil
        }
    }
}

private enum AssetCategory: String, CaseIterable, Identifiable {
    case stocks = "Stocks"
    case etfs = "ETFs"
    case indexFunds = "Index funds"
    case crypto = "Crypto"
    case cash = "Cash"
    case other = "Other"

    var id: String { rawValue }
}

private struct AllocationSlice: Identifiable {
    let category: String
    let value: Double
    var id: String { category }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Holding.name) private var holdings: [Holding]
    @Query(sort: \PortfolioSnapshot.capturedAt) private var snapshots: [PortfolioSnapshot]


    @State private var showingAddHolding = false
    @State private var showingTrading212Import = false
    @State private var isRefreshingPrices = false
    @State private var priceRefreshMessage = "Market prices have not been refreshed yet."
    @State private var lastPriceRefresh: Date?
    @State private var selectedPerformanceRange: PerformanceRange = .oneDay
    @State private var showingDeleteSnapshotsConfirmation = false

    private var visibleSnapshots: [PortfolioSnapshot] {
        guard let cutoff = selectedPerformanceRange.startDate() else { return snapshots }
        return snapshots.filter { $0.capturedAt >= cutoff }
    }

    private var totalValue: Double { holdings.reduce(0) { $0 + $1.marketValue } }
    private var totalCost: Double { holdings.reduce(0) { $0 + $1.costBasis } }
    private var totalProfitLoss: Double { totalValue - totalCost }
    private var totalReturn: Double { totalCost == 0 ? 0 : totalProfitLoss / totalCost * 100 }
    private var allocation: [AllocationSlice] {
        Dictionary(grouping: holdings, by: \.assetType)
            .map { AllocationSlice(category: $0.key, value: $0.value.reduce(0) { $0 + $1.marketValue }) }
            .sorted { $0.value > $1.value }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    portfolioSummary
                    dailyMovementCard
                    allocationSection
                    performanceSection
                    holdingsSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Portfolio")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingTrading212Import = true } label: {
                        Image(systemName: "arrow.down.doc")
                            .font(.headline)
                    }
                    .accessibilityLabel("Import from Trading 212")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAddHolding = true } label: {
                        Image(systemName: "plus")
                            .font(.headline)
                    }
                    .accessibilityLabel("Add holding")
                }
            }
            .sheet(isPresented: $showingAddHolding) {
                AddHoldingView()
            }
            .sheet(isPresented: $showingTrading212Import) {
                Trading212ImportView()
            }
            .task {
                await refreshMarketPrices()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 900_000_000_000)
                    if !Task.isCancelled {
                        await refreshMarketPrices()
                    }
                }
            }
        }
    }

    private var portfolioSummary: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("TOTAL PORTFOLIO VALUE")
                .font(.caption.weight(.bold))
                .tracking(1.1)
                .foregroundStyle(.secondary)

            Text(totalValue, format: .currency(code: "GBP"))
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .contentTransition(.numericText())

            HStack(spacing: 7) {
                Image(systemName: totalProfitLoss >= 0 ? "arrow.up.right" : "arrow.down.right")
                Text(totalProfitLoss, format: .currency(code: "GBP"))
                Text(totalReturn.formatted(.number.precision(.fractionLength(2))) + "%")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(totalProfitLoss >= 0 ? .green : .red)

            Divider().overlay(Color.white.opacity(0.12))

            HStack(alignment: .top) {
                summaryMetric(title: "Invested", value: totalCost)
                Spacer()
                summaryMetric(title: "Holdings", value: Double(holdings.count), isCount: true)
                Spacer()
                summaryMetric(title: "Total return", value: totalReturn, isPercentage: true)
            }
        }
        .padding(20)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
        }
    }

    private func summaryMetric(title: String, value: Double, isCount: Bool = false, isPercentage: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            if isCount {
                Text("\(Int(value))")
                    .font(.headline.weight(.semibold))
            } else if isPercentage {
                Text("\(value, specifier: "%.2f")%")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(value >= 0 ? .green : .red)
            } else {
                Text(value, format: .currency(code: "GBP"))
                    .font(.headline.weight(.semibold))
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
            }
        }
    }

    private var dailyMovementCard: some View {
        HStack(spacing: 13) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 42, height: 42)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))

            VStack(alignment: .leading, spacing: 3) {
                Text("Market prices")
                    .font(.subheadline.weight(.semibold))
                Text(priceRefreshMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let lastPriceRefresh {
                    Text("Last checked: " + lastPriceRefresh.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            Button {
                Task { await refreshMarketPrices() }
            } label: {
                if isRefreshingPrices {
                    ProgressView()
                        .frame(width: 34, height: 34)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.headline)
                        .frame(width: 34, height: 34)
                }
            }
            .buttonStyle(.bordered)
            .disabled(isRefreshingPrices)
            .accessibilityLabel("Refresh market prices")
        }
        .padding(15)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    @MainActor
    private func refreshMarketPrices() async {
        guard !isRefreshingPrices else { return }
        let eligibleHoldings = holdings.filter {
            ["Stocks", "ETFs", "Index funds", "Crypto"].contains($0.assetType)
        }
        guard !eligibleHoldings.isEmpty else {
            priceRefreshMessage = holdings.isEmpty
                ? "Add a stock, ETF, index fund or crypto holding to fetch prices."
                : "Cash and other assets keep their manually entered values."
            recordPortfolioSnapshot()
            return
        }

        isRefreshingPrices = true
        defer { isRefreshingPrices = false }

        let service = MarketPriceService()
        var updated = 0
        var updatedVanguardFund = false
        var failures: [String] = []

        for holding in eligibleHoldings {
            do {
                let quote = try await service.priceInGBP(for: holding.symbol)
                holding.currentPrice = quote.gbp
                holding.currency = "GBP"
                holding.updatedAt = .now
                updated += 1
                if quote.sourceName == "Vanguard daily NAV" {
                    updatedVanguardFund = true
                }
            } catch {
                failures.append(holding.symbol)
            }
        }

        lastPriceRefresh = .now
        recordPortfolioSnapshot()
        let navNote = updatedVanguardFund ? " Vanguard Global All Cap is priced using its published daily NAV." : ""
        if failures.isEmpty {
            priceRefreshMessage = "Updated \(updated) holding\(updated == 1 ? "" : "s") in GBP." + navNote
        } else if updated == 0 {
            priceRefreshMessage = "No prices updated. Check ticker formats and internet access."
        } else {
            priceRefreshMessage = "Updated \(updated); couldn't fetch: \(failures.joined(separator: ", "))." + navNote
        }
    }

    private var allocationSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeading("Asset allocation", subtitle: "Breakdown by current market value")

            if allocation.isEmpty {
                emptySectionMessage("Add holdings to see your asset allocation.")
            } else {
                HStack(spacing: 18) {
                    Chart(allocation) { item in
                        SectorMark(
                            angle: .value("Value", item.value),
                            innerRadius: .ratio(0.68),
                            angularInset: 2
                        )
                        .foregroundStyle(by: .value("Asset type", item.category))
                        .cornerRadius(4)
                    }
                    .chartLegend(.hidden)
                    .frame(width: 142, height: 142)
                    .overlay {
                        VStack(spacing: 2) {
                            Text("ASSETS")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(.secondary)
                            Text("\(holdings.count)")
                                .font(.title2.bold())
                        }
                    }

                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(allocation) { item in
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(categoryColor(for: item.category))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.category)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text(item.value, format: .currency(code: "GBP"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 2)
                                Text(totalValue > 0 ? "\(item.value / totalValue * 100, specifier: "%.1f")%" : "0%")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                            }
                        }
                    }
                }
                .padding(16)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    private var performanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Performance", subtitle: "Recorded portfolio value · GBP")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(PerformanceRange.allCases) { range in
                        Button {
                            selectedPerformanceRange = range
                        } label: {
                            Text(range.rawValue)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .background(
                                    selectedPerformanceRange == range ? Color.accentColor : Color(uiColor: .tertiarySystemBackground),
                                    in: Capsule()
                                )
                                .foregroundStyle(selectedPerformanceRange == range ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                if let latest = visibleSnapshots.last {
                    Text(latest.totalValue, format: .currency(code: "GBP"))
                        .font(.title2.bold())
                        .contentTransition(.numericText())

                    if visibleSnapshots.count >= 2,
                       let first = visibleSnapshots.first {
                        let change = latest.totalValue - first.totalValue
                        let percentage = first.totalValue == 0 ? 0 : change / first.totalValue * 100
                        HStack(spacing: 5) {
                            Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                            Text(change, format: .currency(code: "GBP"))
                            Text("\(percentage, specifier: "%.2f")%")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(change >= 0 ? .green : .red)
                    }

                    if visibleSnapshots.count >= 2 {
                        Chart(visibleSnapshots) { snapshot in
                            AreaMark(
                                x: .value("Time", snapshot.capturedAt),
                                y: .value("Value", snapshot.totalValue)
                            )
                            .foregroundStyle(Color.accentColor.opacity(0.12))
                            .interpolationMethod(.catmullRom)

                            LineMark(
                                x: .value("Time", snapshot.capturedAt),
                                y: .value("Value", snapshot.totalValue)
                            )
                            .foregroundStyle(Color.accentColor)
                            .lineStyle(StrokeStyle(lineWidth: 2.5))
                            .interpolationMethod(.catmullRom)
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 4))
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                                AxisValueLabel(format: .currency(code: "GBP").precision(.fractionLength(0)))
                            }
                        }
                        .frame(height: 190)
                    } else {
                        Text("One snapshot recorded so far. More points will appear as prices refresh.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 130, alignment: .center)
                    }

                    Text("Last snapshot: " + latest.capturedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("Building your portfolio history")
                        .font(.subheadline.weight(.semibold))
                    Text("Snapshots are recorded when prices refresh. Keep the app open for regular 15-minute updates; iOS may pause refreshes in the background. Historical data starts with this version.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !snapshots.isEmpty {
                    Divider()
                    Button(role: .destructive) {
                        showingDeleteSnapshotsConfirmation = true
                    } label: {
                        Label("Delete all snapshots (\(snapshots.count))", systemImage: "trash")
                            .font(.caption.weight(.medium))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(17)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
        }
        .confirmationDialog("Delete all portfolio snapshots?", isPresented: $showingDeleteSnapshotsConfirmation, titleVisibility: .visible) {
            Button("Delete all snapshots", role: .destructive) {
                deleteAllSnapshots()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently clears the performance history stored on this iPhone. Your holdings and transactions will not be affected.")
        }
    }

    @MainActor
    private func deleteAllSnapshots() {
        let storedSnapshots = (try? modelContext.fetch(FetchDescriptor<PortfolioSnapshot>())) ?? []
        for snapshot in storedSnapshots {
            modelContext.delete(snapshot)
        }
        try? modelContext.save()
    }

    @MainActor
    private func recordPortfolioSnapshot() {
        guard !holdings.isEmpty else { return }
        let now = Date.now
        var descriptor = FetchDescriptor<PortfolioSnapshot>(
            sortBy: [SortDescriptor(\PortfolioSnapshot.capturedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1

        if let latest = try? modelContext.fetch(descriptor).first,
           now.timeIntervalSince(latest.capturedAt) < 15 * 60 {
            latest.capturedAt = now
            latest.totalValue = totalValue
            latest.totalCostBasis = totalCost
        } else {
            modelContext.insert(PortfolioSnapshot(
                capturedAt: now,
                totalValue: totalValue,
                totalCostBasis: totalCost
            ))
        }
        try? modelContext.save()
    }

    private var holdingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Holdings")
                    .font(.title3.bold())
                Spacer()
                Text("\(holdings.count) assets")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button { showingAddHolding = true } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
                .accessibilityLabel("Add holding")
                .padding(.leading, 5)
            }

            if holdings.isEmpty {
                emptySectionMessage("Your holdings will appear here once you add your first asset.")
            } else {
                VStack(spacing: 0) {
                    ForEach(holdings) { holding in
                        NavigationLink {
                            HoldingDetailView(holding: holding)
                        } label: {
                            HoldingRow(holding: holding)
                        }
                        .buttonStyle(.plain)
                        if holding.id != holdings.last?.id {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    private func sectionHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title3.bold())
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func emptySectionMessage(_ message: String) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(17)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func categoryColor(for category: String) -> Color {
        let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal]
        let categories = AssetCategory.allCases.map(\.rawValue)
        return palette[categories.firstIndex(of: category).map { $0 % palette.count } ?? 0]
    }
}

private struct HoldingRow: View {
    let holding: Holding

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.15))
                .frame(width: 42, height: 42)
                .overlay {
                    Text(String(holding.symbol.prefix(2)).uppercased())
                        .font(.caption.bold())
                        .foregroundStyle(Color.accentColor)
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(holding.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(holding.symbol.uppercased()) · \(holding.assetType)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("\(holding.units.formatted()) units")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(holding.marketValue, format: .currency(code: "GBP"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("\(holding.profitLoss >= 0 ? "+" : "")\(holding.profitLoss, format: .currency(code: "GBP"))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(holding.profitLoss >= 0 ? .green : .red)
                Text("\(holding.profitLossPercentage, specifier: "%.2f")%")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(holding.profitLoss >= 0 ? .green : .red)
            }
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

private struct HoldingDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var showingEditHolding = false
    @State private var showingAddTransaction = false
    @Query(sort: \PortfolioTransaction.date, order: .reverse) private var allTransactions: [PortfolioTransaction]
    let holding: Holding

    private var holdingTransactions: [PortfolioTransaction] {
        allTransactions.filter { $0.holdingSymbol == holding.symbol }
    }

    var body: some View {
        List {
            Section("Position") {
                LabeledContent("Market value", value: holding.marketValue.formatted(.currency(code: "GBP")))
                LabeledContent("Units", value: holding.units.formatted())
                LabeledContent("Average buy price", value: holding.averageBuyPrice.formatted(.currency(code: "GBP")))
                LabeledContent("Current price", value: holding.currentPrice.formatted(.currency(code: "GBP")))
                LabeledContent("Cost basis", value: holding.costBasis.formatted(.currency(code: "GBP")))
            }
            Section("Performance") {
                LabeledContent("Profit / loss", value: holding.profitLoss.formatted(.currency(code: "GBP")))
                LabeledContent("Return", value: holding.profitLossPercentage.formatted(.number.precision(.fractionLength(2))) + "%")
                LabeledContent("Last price entry", value: holding.updatedAt.formatted(date: .abbreviated, time: .shortened))
            }
            Section {
                Button {
                    showingAddTransaction = true
                } label: {
                    Label("Record transaction", systemImage: "plus.circle")
                }
                if holdingTransactions.isEmpty {
                    Text("No transactions recorded yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(holdingTransactions) { transaction in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(transaction.type)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(transaction.date, format: .dateTime.day().month().year())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            HStack {
                                Text(transactionSummary(transaction))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if transaction.type == "Sell" {
                                    Text(transaction.realisedProfitLoss, format: .currency(code: "GBP"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(transaction.realisedProfitLoss >= 0 ? .green : .red)
                                } else {
                                    Text(transaction.grossValue, format: .currency(code: "GBP"))
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            if !transaction.notes.isEmpty {
                                Text(transaction.notes)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            } header: {
                Text("Transaction history")
            }
            Section {
                Button {
                    showingEditHolding = true
                } label: {
                    Label("Edit holding", systemImage: "pencil")
                }
                Button("Delete holding", role: .destructive) {
                    modelContext.delete(holding)
                    dismiss()
                }
            }
        }
        .navigationTitle(holding.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingEditHolding) {
            AddHoldingView(holding: holding)
        }
        .sheet(isPresented: $showingAddTransaction) {
            AddPortfolioTransactionView(holding: holding)
        }
    }

    private func transactionSummary(_ transaction: PortfolioTransaction) -> String {
        if transaction.type == "Buy" || transaction.type == "Sell" {
            return "\(transaction.units.formatted()) units @ \(transaction.unitPrice.formatted(.currency(code: "GBP")))"
        }
        return transaction.type == "Dividend" ? "Dividend received" : "Fee recorded"
    }
}

private struct AddPortfolioTransactionView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let holding: Holding

    private let types = ["Buy", "Sell", "Dividend", "Fee"]
    @State private var type = "Buy"
    @State private var date = Date.now
    @State private var units = ""
    @State private var unitPrice = ""
    @State private var fee = "0"
    @State private var cashAmount = ""
    @State private var notes = ""

    private var isTrade: Bool { type == "Buy" || type == "Sell" }
    private var canSave: Bool {
        if isTrade {
            guard let quantity = Double(units), quantity > 0,
                  let price = Double(unitPrice), price >= 0,
                  let transactionFee = Double(fee), transactionFee >= 0 else { return false }
            return type != "Sell" || quantity <= holding.units
        }
        return (Double(cashAmount) ?? 0) > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Transaction") {
                    Picker("Type", selection: $type) {
                        ForEach(types, id: \.self) { Text($0).tag($0) }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }
                if isTrade {
                    Section("Trade details · GBP") {
                        TextField("Units", text: $units).keyboardType(.decimalPad)
                        TextField("Price per unit (£)", text: $unitPrice).keyboardType(.decimalPad)
                        TextField("Trading fee (£)", text: $fee).keyboardType(.decimalPad)
                        if type == "Sell" {
                            Text("Estimated realised P/L: \(estimatedRealisedProfitLoss.formatted(.currency(code: "GBP")))")
                                .font(.footnote)
                                .foregroundStyle(estimatedRealisedProfitLoss >= 0 ? .green : .red)
                        }
                    }
                } else {
                    Section("Amount · GBP") {
                        TextField(type == "Dividend" ? "Dividend received (£)" : "Fee amount (£)", text: $cashAmount)
                            .keyboardType(.decimalPad)
                    }
                }
                Section("Notes") {
                    TextField("Optional note", text: $notes, axis: .vertical)
                }
                Section {
                    Text(type == "Buy"
                         ? "A buy increases your units and recalculates your average cost, including fees."
                         : type == "Sell"
                            ? "A sale reduces your units and records realised profit or loss using your average cost."
                            : type == "Dividend"
                                ? "Dividends are recorded as income. They do not automatically change your cash holding."
                                : "Fees are recorded separately and do not automatically change your cash holding.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Record transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveTransaction() }
                        .disabled(!canSave)
                }
            }
        }
    }

    private var estimatedRealisedProfitLoss: Double {
        (Double(units) ?? 0) * ((Double(unitPrice) ?? 0) - holding.averageBuyPrice) - (Double(fee) ?? 0)
    }

    private func saveTransaction() {
        if isTrade {
            guard let quantity = Double(units),
                  let price = Double(unitPrice),
                  let transactionFee = Double(fee) else { return }

            var realised = 0.0
            if type == "Buy" {
                let newUnits = holding.units + quantity
                let newCost = holding.costBasis + quantity * price + transactionFee
                holding.units = newUnits
                holding.averageBuyPrice = newCost / newUnits
            } else {
                realised = quantity * (price - holding.averageBuyPrice) - transactionFee
                holding.units = max(0, holding.units - quantity)
            }

            modelContext.insert(PortfolioTransaction(
                holdingSymbol: holding.symbol,
                holdingName: holding.name,
                type: type,
                date: date,
                units: quantity,
                unitPrice: price,
                fee: transactionFee,
                realisedProfitLoss: realised,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        } else {
            guard let amount = Double(cashAmount) else { return }
            modelContext.insert(PortfolioTransaction(
                holdingSymbol: holding.symbol,
                holdingName: holding.name,
                type: type,
                date: date,
                cashAmount: amount,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }

        dismiss()
    }
}

private struct AddHoldingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let holding: Holding?

    @State private var name: String
    @State private var symbol: String
    @State private var category: AssetCategory
    @State private var units: String
    @State private var averageBuyPrice: String
    @State private var currentPrice: String

    init(holding: Holding? = nil) {
        self.holding = holding
        _name = State(initialValue: holding?.name ?? "")
        _symbol = State(initialValue: holding?.symbol ?? "")
        _category = State(initialValue: AssetCategory(rawValue: holding?.assetType ?? "") ?? .stocks)
        _units = State(initialValue: holding.map { String($0.units) } ?? "")
        _averageBuyPrice = State(initialValue: holding.map { String($0.averageBuyPrice) } ?? "")
        _currentPrice = State(initialValue: holding.map { String($0.currentPrice) } ?? "")
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (Double(units) ?? 0) > 0 &&
        (Double(averageBuyPrice) ?? -1) >= 0 &&
        (currentPrice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (Double(currentPrice) ?? -1) >= 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Asset") {
                    TextField("Name (e.g. Vanguard S&P 500)", text: $name)
                    TextField("Ticker / symbol (e.g. VUAG)", text: $symbol)
                        .textInputAutocapitalization(.characters)
                    Picker("Asset type", selection: $category) {
                        ForEach(AssetCategory.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                }
                Section("Position · GBP") {
                    TextField("Units", text: $units).keyboardType(.decimalPad)
                    TextField("Average buy price (£)", text: $averageBuyPrice).keyboardType(.decimalPad)
                    TextField("Current price (£) · optional", text: $currentPrice).keyboardType(.decimalPad)
                    Text("Leave blank to fetch the current quote automatically for supported stocks, ETFs, index funds and crypto.") 
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Text("For automatic quotes, enter Yahoo Finance symbols (for example VUAG.L, AAPL or ETH-GBP. For Vanguard FTSE Global All Cap, use VAFTGAG or ISIN GB00BD3RZ582; its daily NAV is sourced from Vanguard. Cash and other assets remain manual. Quotes are converted to GBP automatically.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(holding == nil ? "Add holding" : "Edit holding")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveHolding() }
                        .disabled(!canSave)
                }
            }
        }
    }

    private func saveHolding() {
        guard let unitsValue = Double(units),
              let averageValue = Double(averageBuyPrice) else { return }
        let currentValue = currentPrice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? 0
            : (Double(currentPrice) ?? 0)

        if let holding {
            holding.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            holding.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            holding.assetType = category.rawValue
            holding.units = unitsValue
            holding.averageBuyPrice = averageValue
            holding.currentPrice = currentValue
            holding.updatedAt = .now
        } else {
            let newHolding = Holding(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                symbol: symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                assetType: category.rawValue,
                units: unitsValue,
                averageBuyPrice: averageValue,
                currentPrice: currentValue
            )
            modelContext.insert(newHolding)
        }
        dismiss()
    }
}
