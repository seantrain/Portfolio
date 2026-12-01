import SwiftUI
import SwiftData
import Charts

private enum PortfolioTab: String, CaseIterable {
    case overview = "Overview"
    case stocks = "Stocks"
    case stocksISA = "Stocks ISA"
    case cash = "Cash"
    case crypto = "Crypto"
    case property = "Property"

    var symbol: String {
        switch self {
        case .overview: return "chart.pie.fill"
        case .stocks: return "chart.line.uptrend.xyaxis"
        case .stocksISA: return "building.columns"
        case .cash: return "banknote"
        case .crypto: return "bitcoinsign.circle"
        case .property: return "house"
        }
    }
}

@Model
final class CashAccount {
    var name: String
    var balance: Double
    var updatedAt: Date

    init(name: String, balance: Double) {
        self.name = name
        self.balance = balance
        self.updatedAt = .now
    }
}

@Model
final class PropertyAsset {
    var name: String
    var currentValue: Double
    var mortgageBalance: Double
    var updatedAt: Date

    init(name: String, currentValue: Double, mortgageBalance: Double) {
        self.name = name
        self.currentValue = currentValue
        self.mortgageBalance = mortgageBalance
        self.updatedAt = .now
    }

    var equity: Double { currentValue - mortgageBalance }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var holdings: [Holding]
    @Query private var cashAccounts: [CashAccount]
    @Query private var properties: [PropertyAsset]
    @Query(sort: \PortfolioSnapshot.capturedAt) private var snapshots: [PortfolioSnapshot]
    @State private var isRefreshing = false

    private var investmentValue: Double { holdings.reduce(0) { $0 + $1.marketValue } }
    private var cashValue: Double { cashAccounts.reduce(0) { $0 + $1.balance } }
    private var propertyEquity: Double { properties.reduce(0) { $0 + $1.equity } }
    private var totalValue: Double { investmentValue + cashValue + propertyEquity }

    var body: some View {
        TabView {
            OverviewTabView(holdings: holdings, cashAccounts: cashAccounts,
                            properties: properties, snapshots: snapshots,
                            totalValue: totalValue)
                .tabItem { Label("Overview", systemImage: PortfolioTab.overview.symbol) }

            HoldingSectionView(title: "Stocks", account: "Stocks GIA", holdings: holdings,
                               allowImport: true, accountType: "Stocks GIA")
                .tabItem { Label("Stocks", systemImage: PortfolioTab.stocks.symbol) }

            HoldingSectionView(title: "Stocks ISA", account: "Stocks ISA", holdings: holdings,
                               allowImport: true, accountType: "Stocks ISA")
                .tabItem { Label("Stocks ISA", systemImage: PortfolioTab.stocksISA.symbol) }

            CashTabView(accounts: cashAccounts)
                .tabItem { Label("Cash", systemImage: PortfolioTab.cash.symbol) }

            HoldingSectionView(title: "Crypto", account: "Crypto", holdings: holdings,
                               allowImport: false)
                .tabItem { Label("Crypto", systemImage: PortfolioTab.crypto.symbol) }

            PropertyTabView(properties: properties)
                .tabItem { Label("Property", systemImage: PortfolioTab.property.symbol) }
        }
        .tint(.accentColor)
        .task {
            await refreshPrices()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 900_000_000_000)
                if !Task.isCancelled { await refreshPrices() }
            }
        }
    }

    @MainActor
    private func refreshPrices() async {
        guard !isRefreshing else { return }
        let eligible = holdings.filter { $0.assetType != "Cash" && $0.assetType != "Other" }
        guard !eligible.isEmpty else {
            recordSnapshot()
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        let service = MarketPriceService()
        for holding in eligible {
            do {
                let quote = try await service.priceInGBP(for: holding.symbol)
                holding.currentPrice = quote.gbp
                holding.currency = "GBP"
                holding.updatedAt = .now
            } catch {
                // Retain the last successfully retrieved price.
            }
        }
        recordSnapshot()
    }

    @MainActor
    private func recordSnapshot() {
        let total = totalValue
        guard total > 0 else { return }
        let now = Date.now
        var descriptor = FetchDescriptor<PortfolioSnapshot>(
            sortBy: [SortDescriptor(\PortfolioSnapshot.capturedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        if let latest = try? modelContext.fetch(descriptor).first,
           now.timeIntervalSince(latest.capturedAt) < 15 * 60 {
            latest.capturedAt = now
            latest.totalValue = total
        } else {
            modelContext.insert(PortfolioSnapshot(capturedAt: now, totalValue: total,
                                                  totalCostBasis: holdings.reduce(0) { $0 + $1.costBasis }))
        }
        try? modelContext.save()
    }
}

private struct OverviewTabView: View {
    let holdings: [Holding]
    let cashAccounts: [CashAccount]
    let properties: [PropertyAsset]
    let snapshots: [PortfolioSnapshot]
    let totalValue: Double

    private var stocks: Double {
        holdings.filter { $0.assetType != "Crypto" && $0.accountType != "Stocks ISA" }
            .reduce(0) { $0 + $1.marketValue }
    }
    private var isa: Double {
        holdings.filter { $0.accountType == "Stocks ISA" }.reduce(0) { $0 + $1.marketValue }
    }
    private var crypto: Double {
        holdings.filter { $0.assetType == "Crypto" }.reduce(0) { $0 + $1.marketValue }
    }
    private var cash: Double { cashAccounts.reduce(0) { $0 + $1.balance } }
    private var equity: Double { properties.reduce(0) { $0 + $1.equity } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("TOTAL NET WORTH")
                            .font(.caption.weight(.bold)).tracking(1.1)
                            .foregroundStyle(.secondary)
                        Text(totalValue, format: .currency(code: "GBP"))
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .minimumScaleFactor(0.65).lineLimit(1)
                        Text("Combined value across all six portfolio areas")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 22))

                    VStack(alignment: .leading, spacing: 14) {
                        Text("Portfolio breakdown").font(.title3.bold())
                        breakdownRow("Stocks · GIA", value: stocks, total: totalValue, icon: "chart.line.uptrend.xyaxis")
                        breakdownRow("Stocks ISA", value: isa, total: totalValue, icon: "building.columns")
                        breakdownRow("Cash", value: cash, total: totalValue, icon: "banknote")
                        breakdownRow("Crypto", value: crypto, total: totalValue, icon: "bitcoinsign.circle")
                        breakdownRow("Property equity", value: equity, total: totalValue, icon: "house")
                    }
                    .padding(17).background(Color(uiColor: .secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 20))

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Portfolio history").font(.title3.bold())
                        if snapshots.count > 1 {
                            Chart(snapshots) { point in
                                AreaMark(x: .value("Date", point.capturedAt),
                                         y: .value("Value", point.totalValue))
                                    .foregroundStyle(Color.accentColor.opacity(0.13))
                                LineMark(x: .value("Date", point.capturedAt),
                                         y: .value("Value", point.totalValue))
                                    .foregroundStyle(Color.accentColor)
                                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                            }
                            .chartYAxis {
                                AxisMarks(position: .leading) {
                                    AxisValueLabel(format: .currency(code: "GBP").precision(.fractionLength(0)))
                                }
                            }
                            .frame(height: 190)
                        } else {
                            Text("History will appear as portfolio snapshots are recorded.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(17).background(Color(uiColor: .secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 20))
                }
                .padding(18)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Overview")
        }
    }

    private func breakdownRow(_ title: String, value: Double, total: Double, icon: String) -> some View {
        VStack(spacing: 7) {
            HStack {
                Label(title, systemImage: icon).font(.subheadline)
                Spacer()
                Text(value, format: .currency(code: "GBP")).font(.subheadline.weight(.semibold))
                Text(total > 0 ? "\(value / total * 100, specifier: "%.1f")%" : "0%")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(uiColor: .tertiarySystemFill))
                    Capsule().fill(Color.accentColor)
                        .frame(width: proxy.size.width * (total > 0 ? max(0, min(1, value / total)) : 0))
                }
            }.frame(height: 6)
        }
    }
}

private struct HoldingSectionView: View {
    let title: String
    let account: String
    let holdings: [Holding]
    let allowImport: Bool
    let accountType: String
    @State private var showingAdd = false
    @State private var showingImport = false

    private var filtered: [Holding] {
        if account == "Crypto" { return holdings.filter { $0.assetType == "Crypto" } }
        if account == "Stocks ISA" { return holdings.filter { $0.accountType == "Stocks ISA" && $0.assetType != "Crypto" } }
        return holdings.filter { $0.accountType != "Stocks ISA" && $0.assetType != "Crypto" }
    }
    private var total: Double { filtered.reduce(0) { $0 + $1.marketValue } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(total, format: .currency(code: "GBP"))
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("\(filtered.count) holdings").font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
                Section(title) {
                    if filtered.isEmpty {
                        ContentUnavailableView("No holdings yet",
                            systemImage: account == "Crypto" ? "bitcoinsign.circle" : "chart.line.uptrend.xyaxis",
                            description: Text("Tap + to add your first holding."))
                    } else {
                        ForEach(filtered) { holding in
                            NavigationLink {
                                HoldingDetailView(holding: holding)
                            } label: {
                                HoldingRow(holding: holding)
                            }
                        }
                    }
                }
            }
            .navigationTitle(title)
            .toolbar {
                if allowImport {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showingImport = true } label: {
                            Image(systemName: "square.and.arrow.down")
                        }.accessibilityLabel("Import account data")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add holding")
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddHoldingView(defaultAccount: account == "Crypto" ? "Stocks GIA" : account,
                               cryptoOnly: account == "Crypto")
            }
            .sheet(isPresented: $showingImport) { Trading212ImportView(accountType: accountType) }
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
                Text("\(holding.symbol) · \(holding.assetType)").font(.caption).foregroundStyle(.secondary)
                Text("\(holding.units.formatted()) units").font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(holding.marketValue, format: .currency(code: "GBP")).font(.subheadline.weight(.semibold))
                Text(holding.profitLoss, format: .currency(code: "GBP"))
                    .font(.caption.weight(.medium)).foregroundStyle(holding.profitLoss >= 0 ? .green : .red)
                Text("\(holding.profitLossPercentage, specifier: "%.2f")%")
                    .font(.caption2).foregroundStyle(holding.profitLoss >= 0 ? .green : .red)
            }
        }.padding(.vertical, 5)
    }
}

private struct HoldingDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var showingEdit = false
    let holding: Holding

    var body: some View {
        List {
            Section("Position") {
                LabeledContent("Market value", value: holding.marketValue.formatted(.currency(code: "GBP")))
                LabeledContent("Units", value: holding.units.formatted())
                LabeledContent("Average buy price", value: holding.averageBuyPrice.formatted(.currency(code: "GBP")))
                LabeledContent("Current price", value: holding.currentPrice.formatted(.currency(code: "GBP")))
                LabeledContent("Cost basis", value: holding.costBasis.formatted(.currency(code: "GBP")))
                LabeledContent("Account", value: holding.assetType == "Crypto" ? "Crypto" : (holding.accountType ?? "Stocks GIA"))
            }
            Section("Performance") {
                LabeledContent("Profit / loss", value: holding.profitLoss.formatted(.currency(code: "GBP")))
                LabeledContent("Return", value: holding.profitLossPercentage.formatted(.number.precision(.fractionLength(2))) + "%")
            }
            Section {
                Button("Edit holding") { showingEdit = true }
                Button("Delete holding", role: .destructive) {
                    modelContext.delete(holding)
                    dismiss()
                }
            }
        }
        .navigationTitle(holding.name).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingEdit) { AddHoldingView(holding: holding, cryptoOnly: holding.assetType == "Crypto") }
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
    @State private var units: String
    @State private var averagePrice: String
    @State private var currentPrice: String

    init(holding: Holding? = nil, defaultAccount: String = "Stocks GIA", cryptoOnly: Bool = false) {
        self.holding = holding
        self.cryptoOnly = cryptoOnly
        _name = State(initialValue: holding?.name ?? "")
        _symbol = State(initialValue: holding?.symbol ?? "")
        _category = State(initialValue: holding?.assetType ?? (cryptoOnly ? "Crypto" : "Stocks"))
        _account = State(initialValue: holding?.accountType ?? defaultAccount)
        _units = State(initialValue: holding.map { String($0.units) } ?? "")
        _averagePrice = State(initialValue: holding.map { String($0.averageBuyPrice) } ?? "")
        _currentPrice = State(initialValue: holding.map { String($0.currentPrice) } ?? "")
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (Double(units) ?? 0) > 0 && (Double(averagePrice) ?? -1) >= 0 &&
        (currentPrice.isEmpty || (Double(currentPrice) ?? -1) >= 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Asset") {
                    TextField("Name", text: $name)
                    TextField("Ticker / symbol", text: $symbol).textInputAutocapitalization(.characters)
                    if cryptoOnly {
                        LabeledContent("Asset type", value: "Crypto")
                    } else {
                        Picker("Asset type", selection: $category) {
                            ForEach(["Stocks", "ETFs", "Index funds"], id: \.self) { Text($0).tag($0) }
                        }
                        Picker("Account", selection: $account) {
                            Text("Stocks GIA").tag("Stocks GIA")
                            Text("Stocks ISA").tag("Stocks ISA")
                        }
                    }
                }
                Section("Position · GBP") {
                    TextField("Units", text: $units).keyboardType(.decimalPad)
                    TextField("Average buy price (£)", text: $averagePrice).keyboardType(.decimalPad)
                    TextField("Current price (£) · optional", text: $currentPrice).keyboardType(.decimalPad)
                    Text("Leave current price blank to fetch a supported market quote automatically.")
                        .font(.footnote).foregroundStyle(.secondary)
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
        guard let quantity = Double(units), let average = Double(averagePrice) else { return }
        let price = currentPrice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : (Double(currentPrice) ?? 0)
        if let holding {
            holding.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            holding.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            holding.assetType = cryptoOnly ? "Crypto" : category
            holding.accountType = cryptoOnly ? nil : account
            holding.units = quantity
            holding.averageBuyPrice = average
            holding.currentPrice = price
            holding.updatedAt = .now
        } else {
            modelContext.insert(Holding(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                symbol: symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                assetType: cryptoOnly ? "Crypto" : category, units: quantity,
                averageBuyPrice: average, currentPrice: price,
                accountType: cryptoOnly ? nil : account))
        }
        dismiss()
    }
}

private struct CashTabView: View {
    @Environment(\.modelContext) private var modelContext
    let accounts: [CashAccount]
    @State private var showingAdd = false
    private var total: Double { accounts.reduce(0) { $0 + $1.balance } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(total, format: .currency(code: "GBP")).font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("\(accounts.count) cash accounts").font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
                Section("Accounts") {
                    if accounts.isEmpty {
                        ContentUnavailableView("No cash accounts", systemImage: "banknote",
                            description: Text("Add bank accounts, savings and cash balances here."))
                    }
                    ForEach(accounts) { account in
                        NavigationLink {
                            CashAccountDetailView(account: account)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(account.name).font(.subheadline.weight(.semibold))
                                    Text("Updated \(account.updatedAt.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(account.balance, format: .currency(code: "GBP")).font(.subheadline.weight(.semibold))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Cash")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showingAdd = true } label: { Image(systemName: "plus") } } }
            .sheet(isPresented: $showingAdd) { CashAccountFormView() }
        }
    }
}

private struct CashAccountDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var showingEdit = false
    let account: CashAccount
    var body: some View {
        List {
            Section("Balance") { LabeledContent("Current balance", value: account.balance.formatted(.currency(code: "GBP"))) }
            Section {
                Button("Edit account") { showingEdit = true }
                Button("Delete account", role: .destructive) { modelContext.delete(account); dismiss() }
            }
        }
        .navigationTitle(account.name)
        .sheet(isPresented: $showingEdit) { CashAccountFormView(account: account) }
    }
}

private struct CashAccountFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let account: CashAccount?
    @State private var name: String
    @State private var balance: String
    init(account: CashAccount? = nil) {
        self.account = account
        _name = State(initialValue: account?.name ?? "")
        _balance = State(initialValue: account.map { String($0.balance) } ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Cash account") {
                    TextField("Account name", text: $name)
                    TextField("Balance (£)", text: $balance).keyboardType(.decimalPad)
                }
            }
            .navigationTitle(account == nil ? "Add cash account" : "Edit cash account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (Double(balance) ?? -1) < 0)
                }
            }
        }
    }
    private func save() {
        guard let amount = Double(balance) else { return }
        if let account {
            account.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            account.balance = amount
            account.updatedAt = .now
        } else {
            modelContext.insert(CashAccount(name: name.trimmingCharacters(in: .whitespacesAndNewlines), balance: amount))
        }
        dismiss()
    }
}

private struct PropertyTabView: View {
    @Environment(\.modelContext) private var modelContext
    let properties: [PropertyAsset]
    @State private var showingAdd = false
    private var totalValue: Double { properties.reduce(0) { $0 + $1.currentValue } }
    private var totalDebt: Double { properties.reduce(0) { $0 + $1.mortgageBalance } }
    private var totalEquity: Double { properties.reduce(0) { $0 + $1.equity } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(totalEquity, format: .currency(code: "GBP"))
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("Net property equity").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text("Property value: \(totalValue, format: .currency(code: "GBP"))")
                            Spacer()
                            Text("Debt: \(totalDebt, format: .currency(code: "GBP"))")
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
                Section("Properties") {
                    if properties.isEmpty {
                        ContentUnavailableView("No properties", systemImage: "house",
                            description: Text("Add a property and its outstanding mortgage. Only net equity contributes to the overview."))
                    }
                    ForEach(properties) { property in
                        NavigationLink {
                            PropertyDetailView(property: property)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(property.name).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(property.equity, format: .currency(code: "GBP")).font(.subheadline.weight(.semibold))
                                }
                                Text("Value \(property.currentValue, format: .currency(code: "GBP")) · Mortgage \(property.mortgageBalance, format: .currency(code: "GBP"))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Property")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showingAdd = true } label: { Image(systemName: "plus") } } }
            .sheet(isPresented: $showingAdd) { PropertyFormView() }
        }
    }
}

private struct PropertyDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var showingEdit = false
    let property: PropertyAsset
    var body: some View {
        List {
            Section("Valuation") {
                LabeledContent("Current property value", value: property.currentValue.formatted(.currency(code: "GBP")))
                LabeledContent("Outstanding mortgage", value: property.mortgageBalance.formatted(.currency(code: "GBP")))
                LabeledContent("Net equity", value: property.equity.formatted(.currency(code: "GBP")))
            }
            Section {
                Button("Edit property") { showingEdit = true }
                Button("Delete property", role: .destructive) { modelContext.delete(property); dismiss() }
            }
        }
        .navigationTitle(property.name)
        .sheet(isPresented: $showingEdit) { PropertyFormView(property: property) }
    }
}

private struct PropertyFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let property: PropertyAsset?
    @State private var name: String
    @State private var value: String
    @State private var mortgage: String
    init(property: PropertyAsset? = nil) {
        self.property = property
        _name = State(initialValue: property?.name ?? "")
        _value = State(initialValue: property.map { String($0.currentValue) } ?? "")
        _mortgage = State(initialValue: property.map { String($0.mortgageBalance) } ?? "0")
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Property") {
                    TextField("Property name", text: $name)
                    TextField("Current market value (£)", text: $value).keyboardType(.decimalPad)
                    TextField("Outstanding mortgage / debt (£)", text: $mortgage).keyboardType(.decimalPad)
                }
                Section {
                    let equity = (Double(value) ?? 0) - (Double(mortgage) ?? 0)
                    LabeledContent("Net equity", value: equity.formatted(.currency(code: "GBP")))
                    Text("Only net equity is included in the overall portfolio value.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(property == nil ? "Add property" : "Edit property")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty ||
                                  (Double(value) ?? -1) < 0 || (Double(mortgage) ?? -1) < 0)
                }
            }
        }
    }
    private func save() {
        guard let marketValue = Double(value), let debt = Double(mortgage) else { return }
        if let property {
            property.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            property.currentValue = marketValue
            property.mortgageBalance = debt
            property.updatedAt = .now
        } else {
            modelContext.insert(PropertyAsset(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                              currentValue: marketValue, mortgageBalance: debt))
        }
        dismiss()
    }
}
