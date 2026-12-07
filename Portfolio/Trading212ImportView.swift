import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import Security
import CryptoKit

private enum Trading212ImportError: LocalizedError {
    case invalidCSV
    case unsupportedCurrency(String)
    case invalidResponse
    case http(Int, String)
    case rateLimited
    case missingCredentials
    case fileTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidCSV: return "The selected file does not look like a Trading 212 CSV export."
        case .unsupportedCurrency(let currency): return "The Trading 212 account uses \(currency). This app currently stores portfolio values in GBP, so importing this account would give misleading totals."
        case .invalidResponse: return "Trading 212 returned data in an unexpected format."
        case .http(let code, let message): return "Trading 212 API error (\(code)): \(message)"
        case .rateLimited: return "Trading 212 is still rate-limiting this account. Wait a minute or two before syncing again."
        case .missingCredentials: return "Enter your Trading 212 API key and secret."
        case .fileTooLarge: return "The selected CSV is too large. Please choose a file smaller than 20 MB."
        }
    }
}

private struct Trading212ImportResult {
    var holdings: Int = 0
    var transactions: Int = 0
    var duplicates: Int = 0
    var ignored: Int = 0

    var summary: String {
        "Imported \(holdings) holdings and \(transactions) transactions. \(duplicates) duplicates skipped; \(ignored) unsupported or incomplete rows ignored."
    }
}

private enum Trading212Keychain {
    private static let service = "com.seantrain.Portfolio.trading212"

    static func read(_ account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    static func save(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            attributes.forEach { insert[$0.key] = $0.value }
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(addStatus)) }
        } else if status != errSecSuccess {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
        SecItemDelete(query as CFDictionary)
    }
}

private final class Trading212RedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "live.trading212.com",
              url.port == nil || url.port == 443,
              url.path.hasPrefix("/api/v0/equity/") else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

private struct Trading212APIClient {
    let apiKey: String
    let apiSecret: String
    private static let host = URL(string: "https://live.trading212.com")!
    private static let redirectDelegate = Trading212RedirectDelegate()
    private static let session = URLSession(configuration: .ephemeral,
                                             delegate: redirectDelegate,
                                             delegateQueue: nil)
    private static let maximumResponseBytes = 10 * 1024 * 1024

    private func validatedURL(for path: String) throws -> URL {
        guard let url = URL(string: path, relativeTo: Self.host)?.absoluteURL,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "live.trading212.com",
              components.port == nil || components.port == 443,
              components.user == nil,
              components.password == nil,
              components.fragment == nil,
              let decodedPath = components.percentEncodedPath.removingPercentEncoding,
              decodedPath.hasPrefix("/api/v0/equity/"),
              !decodedPath.contains("\\"),
              !decodedPath.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw Trading212ImportError.invalidResponse
        }
        return url
    }

    private func request(path: String) async throws -> Any {
        let url = try validatedURL(for: path)
        for attempt in 0...4 {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.httpMethod = "GET"
            let credentials = Data("\(apiKey):\(apiSecret)".utf8).base64EncodedString()
            request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            let (data, response) = try await Self.session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  data.count <= Self.maximumResponseBytes else {
                throw Trading212ImportError.invalidResponse
            }

            if http.statusCode == 429 {
                guard attempt < 4 else { throw Trading212ImportError.rateLimited }
                let resetTimestamp = http.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(Double.init)
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                let delay: TimeInterval
                if let resetTimestamp {
                    delay = min(max(resetTimestamp - Date().timeIntervalSince1970 + 1, 1), 120)
                } else if let retryAfter {
                    delay = min(max(retryAfter, 1), 120)
                } else {
                    delay = min(pow(2, Double(attempt + 1)), 30)
                }
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                continue
            }

            guard (200...299).contains(http.statusCode) else {
                // Do not display or retain server-provided error bodies that may contain sensitive data.
                throw Trading212ImportError.http(http.statusCode, "The API request was rejected.")
            }
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        }
        throw Trading212ImportError.rateLimited
    }

    private func fetchPages(_ initialPath: String) async throws -> [[String: Any]] {
        var nextPath: String? = initialPath
        var collected: [[String: Any]] = []
        var pageCount = 0
        var visitedPaths = Set<String>()
        while let path = nextPath {
            guard pageCount < 200, visitedPaths.insert(path).inserted else {
                throw Trading212ImportError.invalidResponse
            }
            pageCount += 1
            let payload = try await request(path: path)
            if let object = payload as? [String: Any] {
                collected.append(contentsOf: object["items"] as? [[String: Any]] ?? [])
                nextPath = object["nextPagePath"] as? String
            } else if let array = payload as? [[String: Any]] {
                collected.append(contentsOf: array)
                nextPath = nil
            } else {
                throw Trading212ImportError.invalidResponse
            }
        }
        return collected
    }

    func download() async throws -> (summary: [String: Any], positions: [[String: Any]], orders: [[String: Any]], dividends: [[String: Any]], cashTransactions: [[String: Any]]) {
        // Keep requests sequential: Trading 212 applies endpoint limits per account.
        let summaryPayload = try await request(path: "/api/v0/equity/account/summary")
        let summaryObject = summaryPayload as? [String: Any] ?? [:]
        let positions = try await fetchPages("/api/v0/equity/positions")
        let orders = try await fetchPages("/api/v0/equity/history/orders?limit=50")
        let dividends = try await fetchPages("/api/v0/equity/history/dividends?limit=50")
        let transactions = try await fetchPages("/api/v0/equity/history/transactions?limit=50")
        return (summaryObject, positions, orders, dividends, transactions)
    }
}

private enum Trading212CSV {
    static func rows(from text: String) throws -> [[String: String]] {
        let parsed = parse(text)
        guard let header = parsed.first, header.count >= 3, parsed.count > 1 else {
            throw Trading212ImportError.invalidCSV
        }
        let names = header.map { normalize($0) }
        return parsed.dropFirst().compactMap { row in
            guard row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
            var result: [String: String] = [:]
            for (index, name) in names.enumerated() where index < row.count {
                result[name] = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return result
        }
    }

    private static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "\"" {
                if quoted && index + 1 < characters.count && characters[index + 1] == "\"" {
                    field.append("\"")
                    index += 1
                } else {
                    quoted.toggle()
                }
            } else if character == "," && !quoted {
                row.append(field)
                field = ""
            } else if (character == "\n" || character == "\r") && !quoted {
                if character == "\r" && index + 1 < characters.count && characters[index + 1] == "\n" { index += 1 }
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(character)
            }
            index += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    static func normalize(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    static func value(_ row: [String: String], keys: [String]) -> String {
        for key in keys {
            let candidate = row[normalize(key)] ?? ""
            if !candidate.isEmpty { return candidate }
        }
        return ""
    }

    static func number(_ value: String) -> Double {
        let cleaned = value.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "£", with: "").replacingOccurrences(of: "$", with: "").replacingOccurrences(of: "€", with: "").replacingOccurrences(of: " ", with: "")
        return Double(cleaned) ?? 0
    }

    static func date(_ value: String) -> Date {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: value) { return date }
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy", "MM/dd/yyyy HH:mm:ss", "MM/dd/yyyy"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return .now
    }

    static func stableID(_ row: [String: String]) -> String {
        let externalID = value(row, keys: ["id", "transaction id", "order id", "reference"])
        if !externalID.isEmpty { return externalID }
        let canonical = row.keys.sorted().map { "\($0)=\(row[$0] ?? "")" }.joined(separator: "|")
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

private struct ImportedEvent {
    let id: String
    let symbol: String
    let name: String
    let type: String
    let date: Date
    let units: Double
    let price: Double
    let fee: Double
    let cashAmount: Double
    let notes: String
}

struct Trading212ImportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let accountType: String
    private var credentialNamespace: String { accountType == "Stocks ISA" ? "stocksISA" : "stocksGIA" }
    private var apiSource: String { accountType == "Stocks ISA" ? "Trading212-ISA" : "Trading212" }
    @State private var apiKey: String
    @State private var apiSecret: String
    @State private var isBusy = false
    @AppStorage("portfolio.trading212.importInProgress") private var importInProgress = false
    @State private var statusMessage = "Import your Trading 212 history or connect the read-only API."
    @State private var showingFilePicker = false
    @State private var selectedMode = "CSV"
    @State private var automaticallyAllocateISA = true
    private var transactionImportSource: String { accountType == "Stocks ISA" ? "Trading212-ISA CSV" : "Trading212 CSV" }
    @Query(sort: \PortfolioTransaction.date, order: .reverse) private var allTransactions: [PortfolioTransaction]

    init(accountType: String = "Stocks GIA") {
        self.accountType = accountType
        let namespace = accountType == "Stocks ISA" ? "stocksISA" : "stocksGIA"
        let savedKey = Trading212Keychain.read(namespace + ".apiKey")
        let savedSecret = Trading212Keychain.read(namespace + ".apiSecret")
        _apiKey = State(initialValue: savedKey.isEmpty && accountType != "Stocks ISA" ? Trading212Keychain.read("apiKey") : savedKey)
        _apiSecret = State(initialValue: savedSecret.isEmpty && accountType != "Stocks ISA" ? Trading212Keychain.read("apiSecret") : savedSecret)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Import method", selection: $selectedMode) {
                        Text("CSV file").tag("CSV")
                        Text("Direct API").tag("API")
                    }
                    .pickerStyle(.segmented)
                }
                if accountType == "Stocks ISA" {
                    Section("ISA allowance") {
                        Toggle("Automatically allocate ISA allowance", isOn: $automaticallyAllocateISA)
                        Text("When selected, this import allocates this tax year’s stock purchases from Buy transactions only, plus the Trading 212 cash balance once. Dividends, interest and other payments are excluded.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Important") {
                    let folderName = accountType == "Stocks ISA" ? "Trading 212 Stocks ISA" : "Trading 212 Brokerage"
                    Label("This import replaces the existing \(folderName) folder, including its holdings and transaction history. Any manual entries in that folder may be deleted.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if selectedMode == "CSV" {
                    Section("CSV import") {
                        Button {
                            showingFilePicker = true
                        } label: {
                            Label("Choose Trading 212 CSV", systemImage: "doc.badge.arrow.down")
                        }
                        .disabled(isBusy)
                        Text("In Trading 212, open Menu → History → Export. Choose the full available timeframe and include orders, transactions and dividends, then select the downloaded CSV here.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Trading 212 API · read-only") {
                        SecureField("API key", text: $apiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("API secret", text: $apiSecret)
                        Button {
                            Task { await syncAPI() }
                        } label: {
                            Label("Save credentials and sync", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(isBusy || apiKey.isEmpty || apiSecret.isEmpty)
                        Button("Forget saved API credentials", role: .destructive) {
                            Trading212Keychain.delete(account: credentialNamespace + ".apiKey")
                            Trading212Keychain.delete(account: credentialNamespace + ".apiSecret")
                            if accountType != "Stocks ISA" {
                                Trading212Keychain.delete(account: "apiKey")
                                Trading212Keychain.delete(account: "apiSecret")
                            }
                            apiKey = ""
                            apiSecret = ""
                            statusMessage = "Saved API credentials removed from this iPhone."
                        }
                        Text("Create an API key in Trading 212 with account data, portfolio and history permissions only. Do not enable order placement. Credentials are stored in this iPhone's Keychain and are never written to the GitHub project.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Import status") {
                    if isBusy { ProgressView("Importing…") }
                    Text(statusMessage)
                        .font(.footnote)
                        .textSelection(.enabled)
                }
                Section("Imported account activity") {
                    let imported = allTransactions.filter { $0.importSource?.contains("Trading212") == true }
                    if imported.isEmpty {
                        Text("Imported trades, dividends, fees and cash movements will appear here.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(imported.prefix(30))) { transaction in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(transaction.type).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(transaction.date, format: .dateTime.day().month().year())
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                HStack {
                                    Text(transaction.holdingName).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(transaction.grossValue, format: .currency(code: "GBP"))
                                        .font(.caption.weight(.medium))
                                }
                                if !transaction.notes.isEmpty {
                                    Text(transaction.notes).font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
            .navigationTitle("Trading 212")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingFilePicker,
                allowedContentTypes: [.commaSeparatedText, .plainText],
                allowsMultipleSelection: false,
                onCompletion: handleFileSelection
            )
        }
    }

    private func handleFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            statusMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            Task { await importCSV(url) }
        }
    }

    @MainActor
    private func importCSV(_ url: URL) async {
        isBusy = true
        importInProgress = true
        defer { isBusy = false; importInProgress = false }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            if let fileSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               fileSize > 20 * 1024 * 1024 {
                throw Trading212ImportError.fileTooLarge
            }
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            guard data.count <= 20 * 1024 * 1024 else { throw Trading212ImportError.fileTooLarge }
            let csvText = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
            guard let csvText else { throw Trading212ImportError.invalidCSV }
            let rows = try Trading212CSV.rows(from: csvText)
            let events = rows.compactMap { makeCSVEvent($0) }
            guard !events.isEmpty else { throw Trading212ImportError.invalidCSV }
            let holdingCount = rebuildCSVHoldings(from: events, source: transactionImportSource)
            ensureCashHolding(source: transactionImportSource)
            let replacementSymbols = transactionSymbols(for: events, source: transactionImportSource)
            let result = try importEvents(events, source: transactionImportSource, replacingSymbols: replacementSymbols)
            let importedCashInterest = trading212CashInterestTotal(importSource: transactionImportSource)
            if automaticallyAllocateISA {
                automaticallyAllocateISAAllowance(importSource: transactionImportSource)
            }
            try modelContext.save()
            statusMessage = "CSV import complete. \(holdingCount) positions reconstructed from exported trades. Trading 212 cash interest detected: \(importedCashInterest.formatted(.currency(code: "GBP"))). " + result.summary + " Existing Trading 212 transaction history for these holdings was replaced. For accurate positions, export the full available history."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    private func syncAPI() async {
        guard !apiKey.isEmpty, !apiSecret.isEmpty else {
            statusMessage = Trading212ImportError.missingCredentials.localizedDescription
            return
        }
        isBusy = true
        importInProgress = true
        defer { isBusy = false; importInProgress = false }
        do {
            try Trading212Keychain.save(apiKey, account: credentialNamespace + ".apiKey")
            try Trading212Keychain.save(apiSecret, account: credentialNamespace + ".apiSecret")
            let payload = try await Trading212APIClient(apiKey: apiKey, apiSecret: apiSecret).download()
            if let currency = (payload.summary["currencyCode"] as? String) ?? (payload.summary["currency"] as? String),
               !currency.isEmpty, currency.uppercased() != "GBP" {
                throw Trading212ImportError.unsupportedCurrency(currency)
            }

            let holdingCount = upsertAPIHoldings(payload.positions, source: apiSource)
            var events: [ImportedEvent] = []
            events += payload.orders.compactMap { makeAPIEvent($0, forcedType: nil) }
            events += payload.dividends.compactMap { makeAPIEvent($0, forcedType: "Dividend") }
            events += payload.cashTransactions.compactMap { makeAPIEvent($0, forcedType: nil) }
            let replacementSymbols = transactionSymbols(for: events, source: apiSource)
            let result = try importEvents(events, source: apiSource + " API", replacingSymbols: replacementSymbols)
            let importedCashInterest = trading212CashInterestTotal(importSource: apiSource + " API")
            let dividendCount = syncAPIDividends(payload.dividends)
            guard let cashDetails = payload.summary["cash"] as? [String: Any],
                  let availableToTrade = optionalNumeric(cashDetails, keys: ["availableToTrade"]),
                  let cashInPies = optionalNumeric(cashDetails, keys: ["inPies"]),
                  let reservedForOrders = optionalNumeric(cashDetails, keys: ["reservedForOrders"]) else {
                throw Trading212ImportError.invalidResponse
            }
            // Trading 212 reports cash in three mutually exclusive buckets.
            // Include all three so cash inside Pies and pending-order reserves
            // are not omitted from the account's total cash holding.
            let cash = availableToTrade + cashInPies + reservedForOrders
            upsertCashHolding(cash, source: apiSource)
            if automaticallyAllocateISA {
                automaticallyAllocateISAAllowance(importSource: apiSource + " API")
            }
            try modelContext.save()
            statusMessage = "API sync complete. \(holdingCount) open positions synchronised and \(dividendCount) dividends updated. Trading 212 cash interest detected: \(importedCashInterest.formatted(.currency(code: "GBP"))). " + result.summary
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    private func trading212CashInterestTotal(importSource: String) -> Double {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let calendarYear = calendar.component(.year, from: today)
        let aprilSixth = calendar.date(from: DateComponents(year: calendarYear, month: 4, day: 6)) ?? .distantPast
        let year = today >= aprilSixth ? calendarYear : calendarYear - 1
        let start = calendar.date(from: DateComponents(year: year, month: 4, day: 6)) ?? .distantPast
        let end = Calendar.current.date(from: DateComponents(year: year + 1, month: 4, day: 6)) ?? .distantFuture
        let transactions = (try? modelContext.fetch(FetchDescriptor<PortfolioTransaction>())) ?? []
        return transactions
            .filter {
                $0.holdingSymbol == "T212-CASH" &&
                $0.type == "Interest" &&
                $0.date >= start && $0.date < end &&
                $0.importSource == importSource
            }
            .reduce(0) { $0 + abs($1.cashAmount) }
    }

    private func canonicalDividendTicker(_ value: String) -> String {
        var ticker = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for suffix in [".L", ".DE", ".AS", ".PA", ".US"] where ticker.hasSuffix(suffix) {
            ticker = String(ticker.dropLast(suffix.count))
            break
        }
        for suffix in ["_GB_EQ", "_US_EQ", "_DE_EQ", "_NL_EQ", "_FR_EQ"] where ticker.hasSuffix(suffix) {
            ticker = String(ticker.dropLast(suffix.count))
            break
        }
        return ticker.filter { $0.isLetter || $0.isNumber }
    }

    private func dividendHoldingSymbol(for event: ImportedEvent, holdings: [Holding]) -> String {
        let accountHoldings = holdings.filter {
            $0.assetType != "Crypto" && ($0.accountType ?? "Stocks GIA") == accountType
        }
        if let exact = accountHoldings.first(where: {
            $0.symbol.caseInsensitiveCompare(event.symbol) == .orderedSame
        }) {
            return exact.symbol
        }

        // Trading 212 uses exchange-qualified tickers (for example RR_GB_EQ),
        // while manually-created holdings may use RR or Yahoo's RR.L format.
        // Only use a shortened ticker when it identifies one holding in this account.
        let key = canonicalDividendTicker(event.symbol)
        let tickerMatches = accountHoldings.filter { canonicalDividendTicker($0.symbol) == key }
        if tickerMatches.count == 1, let match = tickerMatches.first {
            return match.symbol
        }

        // Instrument names are a safer fallback when a broker changes ticker format.
        let nameKey = event.name.lowercased().filter { $0.isLetter || $0.isNumber }
        if nameKey.count >= 5 {
            let nameMatches = accountHoldings.filter {
                let holdingName = $0.name.lowercased().filter { $0.isLetter || $0.isNumber }
                return holdingName == nameKey || holdingName.contains(nameKey) || nameKey.contains(holdingName)
            }
            if nameMatches.count == 1, let match = nameMatches.first {
                return match.symbol
            }
        }
        return event.symbol
    }

    @MainActor
    private func syncAPIDividends(_ rows: [[String: Any]]) -> Int {
        // Trading 212 dividends include an exchange-qualified ticker, instrument name,
        // account-currency amount, paidOn date and reference.
        var existing = (try? modelContext.fetch(FetchDescriptor<DividendPayment>())) ?? []
        let holdings = (try? modelContext.fetch(FetchDescriptor<Holding>())) ?? []
        var seenIDs = Set<String>()
        var synced = 0
        for row in rows {
            guard let event = makeAPIEvent(row, forcedType: "Dividend"),
                  !event.symbol.isEmpty, event.cashAmount > 0,
                  seenIDs.insert(event.id).inserted else { continue }

            let matchedSymbol = dividendHoldingSymbol(for: event, holdings: holdings)
            let matchedHolding = holdings.first {
                $0.symbol == matchedSymbol && ($0.accountType ?? "Stocks GIA") == accountType
            }
            let matchedName = matchedHolding?.name ?? (event.name.isEmpty ? matchedSymbol : event.name)

            // Include newly inserted rows in the lookup so duplicate records within
            // the same paginated API response cannot create duplicate payments.
            let match = existing.first {
                $0.externalID == event.id &&
                $0.importSource == apiSource &&
                $0.accountType == accountType
            }
            if let match {
                match.holdingSymbol = matchedSymbol
                match.holdingName = matchedName
                match.paymentDate = event.date
                match.amount = event.cashAmount
                match.notes = event.notes
            } else {
                let payment = DividendPayment(
                    holdingSymbol: matchedSymbol,
                    holdingName: matchedName,
                    accountType: accountType,
                    paymentDate: event.date,
                    amount: event.cashAmount,
                    notes: event.notes,
                    externalID: event.id,
                    importSource: apiSource
                )
                modelContext.insert(payment)
                existing.append(payment)
            }
            synced += 1
        }
        try? modelContext.save()
        return synced
    }

    @MainActor
    private func automaticallyAllocateISAAllowance(importSource: String) {
        guard accountType == "Stocks ISA" else { return }
        let dateParts = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        let calendarYear = dateParts.year ?? 2026
        let taxYear = (dateParts.month ?? 1) > 4 || ((dateParts.month ?? 1) == 4 && (dateParts.day ?? 1) >= 6) ? calendarYear : calendarYear - 1
        let start = Calendar.current.date(from: DateComponents(year: taxYear, month: 4, day: 6)) ?? .distantPast
        let end = Calendar.current.date(from: DateComponents(year: taxYear + 1, month: 4, day: 6)) ?? .distantFuture
        let holdings = (try? modelContext.fetch(FetchDescriptor<Holding>())) ?? []
        let transactions = (try? modelContext.fetch(FetchDescriptor<PortfolioTransaction>())) ?? []
        let accountHoldings = holdings.filter { $0.accountType == "Stocks ISA" }
        let taxYearTransactions = transactions
            .filter { $0.date >= start && $0.date < end && $0.importSource == importSource }
            .sorted { $0.date < $1.date }

        // Interest earned inside the ISA is not a new subscription. Treat it as
        // a separate cash pot and apply it to subsequent buy orders first. This
        // means a purchase can be partly allowance-funded and partly interest-funded.
        var availableInterest = 0.0
        var allocatedBySymbol: [String: Double] = [:]
        var totalDeposits = 0.0
        var totalWithdrawals = 0.0
        var totalInterest = 0.0
        var totalBuyOrders = 0.0

        for transaction in taxYearTransactions {
            switch transaction.type {
            case "Deposit":
                totalDeposits += abs(transaction.cashAmount)
            case "Withdrawal":
                totalWithdrawals += abs(transaction.cashAmount)
            case "Interest":
                let interest = abs(transaction.cashAmount)
                totalInterest += interest
                availableInterest += interest
            case "Buy":
                let orderValue = max(0, transaction.grossValue + transaction.fee)
                guard orderValue > 0 else { continue }
                totalBuyOrders += orderValue
                let interestUsed = min(availableInterest, orderValue)
                availableInterest -= interestUsed
                let subscriptionFundedValue = max(0, orderValue - interestUsed)
                let symbol = transaction.holdingSymbol.uppercased()
                allocatedBySymbol[symbol, default: 0] += subscriptionFundedValue
            default:
                // Sales, dividends, fees and other cash movements do not create
                // new subscriptions or count as buy orders for this calculation.
                continue
            }
        }

        // The uninvested Trading 212 cash allocation is the net subscription
        // cash remaining after withdrawals, interest and filled buy orders.
        let allocatedCash = max(0, totalDeposits - totalWithdrawals - totalInterest - totalBuyOrders)

        for holding in accountHoldings where holding.externalSource == apiSource || holding.externalSource == transactionImportSource {
            let allocation: Double
            if holding.externalID == "CASH" && holding.symbol == "T212-CASH" {
                allocation = allocatedCash
            } else {
                allocation = allocatedBySymbol[holding.symbol.uppercased()] ?? 0
            }
            holding.isaAllowanceAllocated = allocation
            holding.isaAllowanceTaxYear = taxYear
        }
        try? modelContext.save()
    }

    @MainActor
    private func transactionSymbols(for events: [ImportedEvent], source: String) -> Set<String> {
        let holdings = (try? modelContext.fetch(FetchDescriptor<Holding>())) ?? []
        var symbols = Set(events.map { $0.symbol.isEmpty ? "T212-CASH" : $0.symbol })
        for holding in holdings where holding.externalSource == source &&
            (holding.accountType ?? "Stocks GIA") == accountType && holding.assetType != "Cash" {
            symbols.insert(holding.symbol)
        }
        return symbols
    }

    private func isTrading212ImportSourceForSelectedAccount(_ importSource: String?) -> Bool {
        guard let importSource, importSource.contains("Trading212") else { return false }
        if accountType == "Stocks ISA" {
            return importSource.hasPrefix("Trading212-ISA")
        }
        return importSource.hasPrefix("Trading212") && !importSource.hasPrefix("Trading212-ISA")
    }

    @MainActor
    private func importEvents(_ events: [ImportedEvent], source: String,
                              replacingSymbols: Set<String>) throws -> Trading212ImportResult {
        let existing = try modelContext.fetch(FetchDescriptor<PortfolioTransaction>())
        // Replace only previously imported Trading 212 rows for this account's holdings.
        // User-created transactions and transactions belonging to other accounts remain untouched.
        for transaction in existing where
            replacingSymbols.contains(transaction.holdingSymbol) &&
            isTrading212ImportSourceForSelectedAccount(transaction.importSource) {
            modelContext.delete(transaction)
        }

        var seenIDs = Set<String>()
        var result = Trading212ImportResult()
        for event in events {
            guard !event.id.isEmpty else { result.ignored += 1; continue }
            let scopedImportID = source + ":" + event.id
            guard seenIDs.insert(scopedImportID).inserted else {
                result.duplicates += 1
                continue
            }
            modelContext.insert(PortfolioTransaction(
                holdingSymbol: event.symbol.isEmpty ? "T212-CASH" : event.symbol,
                holdingName: event.name.isEmpty ? "Trading 212 account" : event.name,
                type: event.type,
                date: event.date,
                units: event.units,
                unitPrice: event.price,
                fee: event.fee,
                cashAmount: event.cashAmount,
                notes: event.notes,
                importSource: source,
                importID: scopedImportID
            ))
            result.transactions += 1
        }
        try modelContext.save()
        return result
    }

    @MainActor
    private func upsertAPIHoldings(_ positions: [[String: Any]], source: String) -> Int {
        var count = 0
        var seenTickers = Set<String>()
        for position in positions {
            let instrument = position["instrument"] as? [String: Any] ?? [:]
            let walletImpact = position["walletImpact"] as? [String: Any] ?? [:]
            let ticker = string(position, keys: ["ticker", "symbol"]).isEmpty
                ? string(instrument, keys: ["ticker", "symbol"])
                : string(position, keys: ["ticker", "symbol"])
            let quantity = numeric(position, keys: ["quantity", "shares", "units"])
            guard !ticker.isEmpty, quantity > 0 else { continue }
            seenTickers.insert(ticker)
            let symbol = yahooSymbol(for: ticker)
            let instrumentName = string(instrument, keys: ["name"])
            let positionName = string(position, keys: ["name", "displayName", "instrumentName"])
            let name = !positionName.isEmpty ? positionName : (!instrumentName.isEmpty ? instrumentName : symbol)
            let accountCost = numeric(walletImpact, keys: ["totalCost"])
            let accountValue = numeric(walletImpact, keys: ["currentValue"])
            let average = accountCost > 0 ? accountCost / quantity : numeric(position, keys: ["averagePricePaid", "averagePrice", "averageBuyPrice"])
            let current = accountValue > 0 ? accountValue / quantity : numeric(position, keys: ["currentPrice", "price", "currentValuePerShare"])
            let matches = (try? modelContext.fetch(FetchDescriptor<Holding>())) ?? []
            if let holding = matches.first(where: { $0.externalSource == source && $0.externalID == ticker }) {
                holding.name = name
                holding.symbol = symbol
                holding.units = quantity
                holding.averageBuyPrice = average
                if current > 0 { holding.currentPrice = current }
                holding.currency = "GBP"
                holding.updatedAt = .now
                holding.externalSource = source
                holding.externalID = ticker
                holding.accountType = accountType == "Stocks ISA" ? "Stocks ISA" : nil
                if holding.platformName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                    holding.platformName = "Trading 212"
                }
            } else {
                modelContext.insert(Holding(name: name, symbol: symbol, assetType: inferAssetType(ticker: ticker, name: name),
                                            units: quantity, averageBuyPrice: average, currentPrice: current,
                                            externalSource: source, externalID: ticker, accountType: accountType == "Stocks ISA" ? "Stocks ISA" : nil,
                                            platformName: "Trading 212"))
            }
            count += 1
        }
        let all = (try? modelContext.fetch(FetchDescriptor<Holding>())) ?? []
        for holding in all where holding.externalSource == source {
            if let ticker = holding.externalID, !seenTickers.contains(ticker) {
                modelContext.delete(holding)
            }
        }
        try? modelContext.save()
        return count
    }

    @MainActor
    private func ensureCashHolding(source: String) {
        let all = (try? modelContext.fetch(FetchDescriptor<Holding>())) ?? []
        let accountCash = all.first(where: {
            $0.externalID == "CASH" &&
            ($0.externalSource == source || $0.externalSource == "Trading212 CSV") &&
            ($0.accountType ?? "Stocks GIA") == accountType
        })
        if let accountCash {
            accountCash.externalSource = source
            accountCash.accountType = accountType == "Stocks ISA" ? "Stocks ISA" : nil
            if accountCash.platformName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                accountCash.platformName = "Trading 212"
            }
            try? modelContext.save()
            return
        }
        modelContext.insert(Holding(name: "Trading 212 cash", symbol: "T212-CASH", assetType: "Cash",
                                    units: 0, averageBuyPrice: 1, currentPrice: 1,
                                    externalSource: source, externalID: "CASH", accountType: accountType == "Stocks ISA" ? "Stocks ISA" : nil,
                                    platformName: "Trading 212"))
        try? modelContext.save()
    }

    @MainActor
    private func upsertCashHolding(_ cash: Double, source: String) {
        let all = (try? modelContext.fetch(FetchDescriptor<Holding>())) ?? []
        let expectedAccountType = accountType == "Stocks ISA" ? "Stocks ISA" : nil
        let csvSource = transactionImportSource
        let matchingCashHoldings = all.filter { holding in
            guard holding.externalID == "CASH",
                  holding.symbol == "T212-CASH",
                  holding.externalSource == source || holding.externalSource == csvSource else { return false }
            return (holding.accountType ?? "Stocks GIA") == accountType
        }

        // Prefer the API-owned record, but adopt the existing CSV cash holding
        // when switching import methods. This prevents stale cash being left
        // alongside a newly-created API holding (particularly in the ISA).
        let holding = matchingCashHoldings.first(where: { $0.externalSource == source })
            ?? matchingCashHoldings.first
        if let holding {
            holding.name = "Trading 212 cash"
            holding.assetType = "Cash"
            holding.units = cash
            holding.averageBuyPrice = 1
            holding.currentPrice = 1
            holding.updatedAt = .now
            holding.externalSource = source
            holding.accountType = expectedAccountType
            if holding.platformName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                holding.platformName = "Trading 212"
            }
            // Remove duplicate imported cash rows for this same account only.
            for duplicate in matchingCashHoldings where duplicate.persistentModelID != holding.persistentModelID {
                modelContext.delete(duplicate)
            }
        } else {
            modelContext.insert(Holding(name: "Trading 212 cash", symbol: "T212-CASH", assetType: "Cash",
                                        units: cash, averageBuyPrice: 1, currentPrice: 1,
                                        externalSource: source, externalID: "CASH", accountType: expectedAccountType,
                                        platformName: "Trading 212"))
        }
        try? modelContext.save()
    }

    @MainActor
    private func rebuildCSVHoldings(from events: [ImportedEvent], source: String) -> Int {
        let grouped = Dictionary(grouping: events.filter { ($0.type == "Buy" || $0.type == "Sell") && !$0.symbol.isEmpty }, by: \.symbol)
        var updated = 0
        for (symbol, trades) in grouped {
            var units = 0.0
            var cost = 0.0
            for trade in trades.sorted(by: { $0.date < $1.date }) {
                if trade.type == "Buy" {
                    let added = trade.units * trade.price + trade.fee
                    cost += added
                    units += trade.units
                } else if trade.type == "Sell", units > 0 {
                    let sold = min(units, trade.units)
                    let average = cost / units
                    units -= sold
                    cost -= average * sold
                }
            }
            guard units > 0 else { continue }
            let all = (try? modelContext.fetch(FetchDescriptor<Holding>())) ?? []
            let existing = all.first(where: {
                $0.symbol.caseInsensitiveCompare(symbol) == .orderedSame &&
                ($0.externalSource == source || $0.externalSource == "Trading212 CSV") &&
                ($0.accountType ?? "Stocks GIA") == accountType
            })
            let name = trades.first(where: { !$0.name.isEmpty })?.name ?? symbol
            if let existing {
                existing.units = units
                existing.averageBuyPrice = cost / units
                existing.externalSource = source
                existing.externalID = symbol
                existing.accountType = accountType == "Stocks ISA" ? "Stocks ISA" : nil
                if existing.platformName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                    existing.platformName = "Trading 212"
                }
                existing.updatedAt = .now
            } else {
                modelContext.insert(Holding(name: name, symbol: symbol, assetType: inferAssetType(ticker: symbol, name: name),
                                            units: units, averageBuyPrice: cost / units, currentPrice: 0,
                                            externalSource: source, externalID: symbol,
                                            accountType: accountType == "Stocks ISA" ? "Stocks ISA" : nil,
                                            platformName: "Trading 212"))
            }
            updated += 1
        }
        try? modelContext.save()
        return updated
    }

    private func makeCSVEvent(_ row: [String: String]) -> ImportedEvent? {
        let action = Trading212CSV.value(row, keys: ["action", "type", "transaction type", "record type", "status"]).lowercased()
        let ticker = Trading212CSV.value(row, keys: ["ticker", "symbol", "instrument", "isin"])
        let name = Trading212CSV.value(row, keys: ["name", "instrument name", "company"])
        let quantity = abs(Trading212CSV.number(Trading212CSV.value(row, keys: ["no. of shares", "shares", "quantity", "units", "filled quantity"])))
        let price = abs(Trading212CSV.number(Trading212CSV.value(row, keys: ["price / share", "price per share", "price", "fill price"])))
        let fee = abs(Trading212CSV.number(Trading212CSV.value(row, keys: ["fee", "fees", "stamp duty", "commission"])))
        let amount = abs(Trading212CSV.number(Trading212CSV.value(row, keys: ["total", "amount", "cash amount", "result", "value"])))
        let dateText = Trading212CSV.value(row, keys: ["time", "date", "timestamp", "created at"])
        let date = Trading212CSV.date(dateText)
        let currency = Trading212CSV.value(row, keys: ["currency"]).uppercased()
        let type: String
        if action.contains("buy") { type = "Buy" }
        else if action.contains("sell") { type = "Sell" }
        else if action.contains("dividend") || action.contains("distribution") { type = "Dividend" }
        else if action.contains("deposit") { type = "Deposit" }
        else if action.contains("withdraw") { type = "Withdrawal" }
        else if action.contains("interest") { type = "Interest" }
        else if action.contains("fee") || action.contains("charge") { type = "Fee" }
        else if action.contains("conversion") || action.contains("exchange") || action.contains("fx") { type = "Currency conversion" }
        else { type = "Other" }
        let cashInterestRow = type == "Interest" && (ticker.isEmpty || ["CASH", "T212-CASH", "INTEREST", "INTEREST ON CASH", "CASH INTEREST"].contains(ticker.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()))
        let symbol = cashInterestRow ? "" : normalizedTicker(ticker)
        let isTrade = type == "Buy" || type == "Sell"
        guard isTrade ? (quantity > 0 && price > 0 && !symbol.isEmpty) : (amount > 0 || quantity > 0 || !action.isEmpty) else { return nil }
        let note = [action, currency].filter { !$0.isEmpty }.joined(separator: " · ")
        return ImportedEvent(id: Trading212CSV.stableID(row), symbol: symbol, name: name, type: type,
                             date: date, units: quantity, price: price, fee: fee,
                             cashAmount: amount, notes: note)
    }

    private func makeAPIEvent(_ row: [String: Any], forcedType: String?) -> ImportedEvent? {
        let order = row["order"] as? [String: Any] ?? row
        let fill = row["fill"] as? [String: Any] ?? row
        let instrument = order["instrument"] as? [String: Any] ?? row["instrument"] as? [String: Any] ?? [:]
        let tickerValue = string(order, keys: ["ticker", "symbol"])
        let ticker = tickerValue.isEmpty ? string(instrument, keys: ["ticker", "symbol"]) : tickerValue
        let instrumentName = string(instrument, keys: ["name"])
        let nameValue = string(order, keys: ["name", "instrumentName", "displayName"])
        let name = nameValue.isEmpty ? instrumentName : nameValue
        let side = string(order, keys: ["side", "action", "transactionType"])
        let rawType = side.isEmpty ? string(fill, keys: ["type", "action", "side"]) : side
        let type: String
        if let forcedType { type = forcedType }
        else {
            let lower = rawType.lowercased()
            if lower.contains("buy") { type = "Buy" }
            else if lower.contains("sell") { type = "Sell" }
            else if lower.contains("dividend") { type = "Dividend" }
            else if lower.contains("deposit") { type = "Deposit" }
            else if lower.contains("withdraw") { type = "Withdrawal" }
            else if lower.contains("interest") { type = "Interest" }
            else if lower.contains("fee") || lower.contains("charge") { type = "Fee" }
            else if lower.contains("transfer") { type = "Transfer" }
            else if lower.contains("convert") || lower.contains("exchange") { type = "Currency conversion" }
            else { type = "Other" }
        }
        let quantity = abs(numeric(fill, keys: ["quantity", "filledQuantity", "shares", "units"])) > 0
            ? abs(numeric(fill, keys: ["quantity", "filledQuantity", "shares", "units"]))
            : abs(numeric(order, keys: ["filledQuantity", "quantity", "shares", "units"]))
        let instrumentPrice = abs(numeric(fill, keys: ["price", "fillPrice", "pricePerShare"])) > 0
            ? abs(numeric(fill, keys: ["price", "fillPrice", "pricePerShare"]))
            : abs(numeric(order, keys: ["fillPrice", "price", "pricePerShare", "averagePrice"]))
        let walletImpact = fill["walletImpact"] as? [String: Any] ?? [:]
        let accountCashImpact = abs(numeric(walletImpact, keys: ["netValue"]))
        let price = quantity > 0 && accountCashImpact > 0
            ? accountCashImpact / quantity
            : instrumentPrice
        let fee = abs(numeric(fill, keys: ["fee", "fees", "commission"]))
        let amount = abs(numeric(row, keys: ["amount", "total", "cashAmount", "dividend", "dividendAmount", "grossAmount", "paidAmount", "result"])) > 0
            ? abs(numeric(row, keys: ["amount", "total", "cashAmount", "dividend", "dividendAmount", "grossAmount", "paidAmount", "result"]))
            : abs(numeric(walletImpact, keys: ["netValue"]))
        var date = apiDate(fill, keys: ["filledAt", "dateTime", "paidOn", "time", "date", "createdAt", "timestamp"])
        if date.timeIntervalSince1970 < 1_000_000 {
            let fallbackDate = apiDate(order, keys: ["createdAt", "dateTime", "time", "date", "timestamp"])
            date = fallbackDate.timeIntervalSince1970 < 1_000_000 ? .now : fallbackDate
        }
        let rawID = string(fill, keys: ["id", "reference", "transactionId"]).isEmpty
            ? string(order, keys: ["id", "orderId", "reference", "transactionId"])
            : string(fill, keys: ["id", "reference", "transactionId"])
        let fallback = "\(ticker)|\(rawType)|\(date.timeIntervalSince1970)|\(quantity)|\(price)|\(amount)"
        let id = rawID.isEmpty ? SHA256.hash(data: Data(fallback.utf8)).map { String(format: "%02x", $0) }.joined() : rawID
        let cashInterestRow = type == "Interest" && (ticker.isEmpty || ["CASH", "T212-CASH", "INTEREST", "INTEREST ON CASH", "CASH INTEREST"].contains(ticker.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()))
        let symbol = cashInterestRow ? "" : normalizedTicker(ticker)
        let isTrade = type == "Buy" || type == "Sell"
        guard isTrade ? quantity > 0 : (amount > 0 || quantity > 0 || !rawType.isEmpty) else { return nil }
        return ImportedEvent(id: id, symbol: symbol, name: name, type: type, date: date,
                             units: quantity, price: price, fee: fee, cashAmount: amount,
                             notes: "Imported from Trading 212 API")
    }

    private func string(_ row: [String: Any], keys: [String]) -> String {
        for key in keys {
            if let value = row[key] as? String, !value.isEmpty { return value }
            if let value = row[key], !(value is NSNull), let number = value as? NSNumber { return number.stringValue }
        }
        return ""
    }

    private func optionalNumeric(_ row: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let value = row[key] as? NSNumber { return value.doubleValue }
            if let value = row[key] as? String, let number = Double(value) { return number }
        }
        return nil
    }

    private func numeric(_ row: [String: Any], keys: [String]) -> Double {
        for key in keys {
            if let value = row[key] as? NSNumber { return value.doubleValue }
            if let value = row[key] as? String, let number = Double(value) { return number }
        }
        return 0
    }

    private func apiDate(_ row: [String: Any], keys: [String]) -> Date {
        for key in keys {
            if let value = row[key] as? NSNumber { return Date(timeIntervalSince1970: value.doubleValue / (value.doubleValue > 10_000_000_000 ? 1000 : 1)) }
            if let value = row[key] as? String {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = formatter.date(from: value) { return date }
                formatter.formatOptions = [.withInternetDateTime]
                if let date = formatter.date(from: value) { return date }
                if let number = Double(value) { return Date(timeIntervalSince1970: number / (number > 10_000_000_000 ? 1000 : 1)) }
            }
        }
        return .distantPast
    }

    private func normalizedTicker(_ ticker: String) -> String {
        let trimmed = ticker.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return yahooSymbol(for: trimmed)
    }

    private func yahooSymbol(for ticker: String) -> String {
        if ticker.hasSuffix("_US_EQ") { return String(ticker.dropLast(6)) }
        if ticker.hasSuffix("_GB_EQ") { return String(ticker.dropLast(6)) + ".L" }
        if ticker.hasSuffix("_DE_EQ") { return String(ticker.dropLast(6)) + ".DE" }
        if ticker.hasSuffix("_NL_EQ") { return String(ticker.dropLast(6)) + ".AS" }
        if ticker.hasSuffix("_FR_EQ") { return String(ticker.dropLast(6)) + ".PA" }
        return ticker
    }

    private func inferAssetType(ticker: String, name: String) -> String {
        let combined = (ticker + " " + name).uppercased()
        if combined.contains("ETF") || combined.contains("UCITS") { return "ETFs" }
        if combined.contains("CRYPTO") || combined.contains("BITCOIN") || combined.contains("ETHEREUM") { return "Crypto" }
        return "Stocks"
    }
}
