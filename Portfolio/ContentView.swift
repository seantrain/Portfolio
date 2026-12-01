import SwiftUI
import SwiftData
import Charts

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
    @State private var showingAddHolding = false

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
                VStack(alignment: .leading, spacing: 22) {
                    portfolioSummary
                    allocationSection
                    holdingsSection
                }
                .padding()
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Portfolio")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAddHolding = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add holding")
                }
            }
            .sheet(isPresented: $showingAddHolding) {
                AddHoldingView()
            }
            .overlay {
                if holdings.isEmpty {
                    ContentUnavailableView(
                        "Your portfolio is empty",
                        systemImage: "chart.pie",
                        description: Text("Add your first holding to start tracking your investments.")
                    )
                    .offset(y: 105)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private var portfolioSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TOTAL PORTFOLIO VALUE")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(totalValue, format: .currency(code: "GBP"))
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            HStack(spacing: 8) {
                Image(systemName: totalProfitLoss >= 0 ? "arrow.up.right" : "arrow.down.right")
                Text(totalProfitLoss, format: .currency(code: "GBP"))
                Text(" (\(totalReturn, specifier: "%.2f")%)")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(totalProfitLoss >= 0 ? .green : .red)

            Divider().overlay(Color.white.opacity(0.12))
            HStack {
                summaryMetric(title: "Invested", value: totalCost)
                Spacer()
                summaryMetric(title: "Holdings", value: Double(holdings.count), isCount: true)
            }
        }
        .padding(18)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private func summaryMetric(title: String, value: Double, isCount: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            if isCount {
                Text("\(Int(value))").font(.headline)
            } else {
                Text(value, format: .currency(code: "GBP")).font(.headline)
            }
        }
    }

    private var allocationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Asset allocation").font(.title3.bold())
            if allocation.isEmpty {
                Text("Allocation will appear when you add holdings.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Chart(allocation) { item in
                    SectorMark(
                        angle: .value("Value", item.value),
                        innerRadius: .ratio(0.62),
                        angularSpacing: 3
                    )
                    .foregroundStyle(by: .value("Asset type", item.category))
                    .cornerRadius(4)
                }
                .frame(height: 190)
                .chartLegend(position: .bottom, alignment: .leading)
            }
        }
    }

    private var holdingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Holdings").font(.title3.bold())
                Spacer()
                Button("Add") { showingAddHolding = true }
                    .font(.subheadline.weight(.semibold))
            }

            if holdings.isEmpty {
                Text("No holdings yet")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(holdings) { holding in
                    NavigationLink {
                        HoldingDetailView(holding: holding)
                    } label: {
                        HoldingRow(holding: holding)
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(Color.white.opacity(0.08))
                }
            }
        }
    }
}

private struct HoldingRow: View {
    let holding: Holding

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 11)
                .fill(Color.accentColor.opacity(0.18))
                .frame(width: 42, height: 42)
                .overlay {
                    Text(String(holding.symbol.prefix(2)).uppercased())
                        .font(.caption.bold())
                        .foregroundStyle(Color.accentColor)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(holding.name).font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(holding.symbol.uppercased()) · \(holding.assetType)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(holding.marketValue, format: .currency(code: "GBP"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text("\(holding.profitLoss >= 0 ? "+" : "")\(holding.profitLoss, format: .currency(code: "GBP"))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(holding.profitLoss >= 0 ? .green : .red)
            }
        }
        .padding(.vertical, 5)
    }
}

private struct HoldingDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let holding: Holding

    var body: some View {
        List {
            LabeledContent("Market value", value: holding.marketValue.formatted(.currency(code: "GBP")))
            LabeledContent("Units", value: holding.units.formatted())
            LabeledContent("Average buy price", value: holding.averageBuyPrice.formatted(.currency(code: "GBP")))
            LabeledContent("Current price", value: holding.currentPrice.formatted(.currency(code: "GBP")))
            LabeledContent("Cost basis", value: holding.costBasis.formatted(.currency(code: "GBP")))
            LabeledContent("Profit / loss", value: holding.profitLoss.formatted(.currency(code: "GBP")))
            LabeledContent("Last updated", value: holding.updatedAt.formatted(date: .abbreviated, time: .shortened))
            Section {
                Button("Delete holding", role: .destructive) {
                    modelContext.delete(holding)
                    dismiss()
                }
            }
        }
        .navigationTitle(holding.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AddHoldingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = ""
    @State private var category = AssetCategory.stocks
    @State private var units = ""
    @State private var averageBuyPrice = ""
    @State private var currentPrice = ""

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty &&
        !symbol.trimmingCharacters(in: .whitespaces).isEmpty &&
        (Double(units) ?? 0) > 0 &&
        (Double(averageBuyPrice) ?? -1) >= 0 &&
        (Double(currentPrice) ?? -1) >= 0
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
                    TextField("Current price (£)", text: $currentPrice).keyboardType(.decimalPad)
                }
                Section {
                    Text("Prices are currently entered manually in GBP. Live market prices and currency conversion will be added in a later stage.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Add holding")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveHolding() }.disabled(!canSave)
                }
            }
        }
    }

    private func saveHolding() {
        guard let unitsValue = Double(units),
              let averageValue = Double(averageBuyPrice),
              let currentValue = Double(currentPrice) else { return }
        let holding = Holding(
            name: name.trimmingCharacters(in: .whitespaces),
            symbol: symbol.trimmingCharacters(in: .whitespaces).uppercased(),
            assetType: category.rawValue,
            units: unitsValue,
            averageBuyPrice: averageValue,
            currentPrice: currentValue
        )
        modelContext.insert(holding)
        dismiss()
    }
}
