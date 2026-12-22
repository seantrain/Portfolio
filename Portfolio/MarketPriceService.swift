import Foundation

struct MarketPriceService {
    struct Price: Sendable {
        let gbp: Double
        let sourceCurrency: String
        let sourceName: String
        let quoteTimestamp: Date?
        let marketStatus: String
    }

    enum PriceError: LocalizedError {
        case invalidSymbol
        case noQuote
        case invalidResponse
        case unsupportedCurrency(String)

        var errorDescription: String? {
            switch self {
            case .invalidSymbol: return "Enter a valid market symbol."
            case .noQuote: return "No current market quote was returned."
            case .invalidResponse: return "The market-data response could not be read."
            case .unsupportedCurrency(let currency): return "Could not convert \(currency) into GBP."
            }
        }
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    static func isVanguardGlobalAllCap(_ symbol: String) -> Bool {
        let normalized = symbol
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
        return [
            "VAFTGAG",
            "VAFTAG",
            "VAFTA",
            "GB00BD3RZ582",
            "0P00018XAR"
        ].contains(normalized)
    }

    struct DividendDates: Sendable {
        let exDividendDate: Date?
        let paymentDate: Date?
    }

    func dividendDates(for symbol: String) async throws -> DividendDates {
        let cleaned = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw PriceError.invalidSymbol }
        let encoded = cleaned.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleaned
        // Yahoo's quoteSummary endpoint requires a session cookie and crumb.
        if let bootstrapURL = URL(string: "https://fc.yahoo.com") {
            var bootstrap = URLRequest(url: bootstrapURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            bootstrap.setValue("Mozilla/5.0 Portfolio-iOS/1.0", forHTTPHeaderField: "User-Agent")
            _ = try? await session.data(for: bootstrap)
        }
        var crumbRequest = URLRequest(url: URL(string: "https://query1.finance.yahoo.com/v1/test/getcrumb")!,
                                      cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        crumbRequest.setValue("Mozilla/5.0 Portfolio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        let (crumbData, crumbResponse) = try await session.data(for: crumbRequest)
        guard let crumbHTTP = crumbResponse as? HTTPURLResponse,
              (200..<300).contains(crumbHTTP.statusCode),
              let crumb = String(data: crumbData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !crumb.isEmpty else { throw PriceError.noQuote }

        var components = URLComponents(string: "https://query1.finance.yahoo.com/v10/finance/quoteSummary/\(encoded)")
        components?.queryItems = [
            URLQueryItem(name: "modules", value: "calendarEvents"),
            URLQueryItem(name: "formatted", value: "false"),
            URLQueryItem(name: "lang", value: "en-US"),
            URLQueryItem(name: "region", value: "US"),
            URLQueryItem(name: "crumb", value: crumb)
        ]
        guard let url = components?.url else { throw PriceError.invalidSymbol }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("Mozilla/5.0 Portfolio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PriceError.noQuote
        }
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let summary = root["quoteSummary"] as? [String: Any],
            let results = summary["result"] as? [[String: Any]],
            let result = results.first,
            let calendar = result["calendarEvents"] as? [String: Any]
        else { throw PriceError.noQuote }

        func dateValue(_ value: Any?) -> Date? {
            if let number = value as? NSNumber, number.doubleValue > 0 {
                return Date(timeIntervalSince1970: number.doubleValue)
            }
            if let object = value as? [String: Any],
               let raw = object["raw"] as? NSNumber, raw.doubleValue > 0 {
                return Date(timeIntervalSince1970: raw.doubleValue)
            }
            return nil
        }
        return DividendDates(
            exDividendDate: dateValue(calendar["exDividendDate"]),
            paymentDate: dateValue(calendar["dividendDate"])
        )
    }

    func priceInGBP(for symbol: String, name: String? = nil) async throws -> Price {
        let cleaned = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty || !(name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PriceError.invalidSymbol
        }

        if Self.isVanguardGlobalAllCap(cleaned) {
            let nav = try await fetchVanguardGlobalAllCapNAV()
            return Price(gbp: nav, sourceCurrency: "GBP", sourceName: "Vanguard daily NAV", quoteTimestamp: nil, marketStatus: "Daily NAV")
        }

        // Trading 212 may export the same Vanguard S&P 500 LSE holding
        // with either VUAGI_EQ or VUAGL_EQ (the final character is easily
        // confused between an uppercase "I" and lowercase "l"). Yahoo Finance
        // uses VUAG.L for this listing.
        let normalizedSymbol = cleaned.uppercased()
        let yahooSymbol: String
        switch normalizedSymbol {
        case "VUAGI_EQ", "VUAGL_EQ":
            yahooSymbol = "VUAG.L"
        // Trading 212 exports Scottish Mortgage as SMTl.EQ. The lowercase
        // trailing "l" is ambiguous with uppercase "I" after normalization.
        // Both normalized variants are mapped to Yahoo's London ticker.
        case "SMTI.EQ", "SMTL.EQ", "SMTI_EQ", "SMTL_EQ":
            yahooSymbol = "SMT.L"
        default:
            yahooSymbol = cleaned
        }
        let quote: (price: Double, currency: String, timestamp: Date, marketStatus: String)
        do {
            // Always prefer the explicit ticker. A company-name lookup is only
            // attempted when Yahoo cannot return a usable quote for that ticker.
            quote = try await fetchYahooQuote(symbol: yahooSymbol)
        } catch {
            guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw error
            }
            quote = try await fetchYahooQuoteByName(name)
        }
        guard quote.price > 0 else { throw PriceError.noQuote }

        // Yahoo reports many London-listed shares in GBp (pence), not GBP.
        // Treating GBp as GBP overstates the holding value by 100x.
        if quote.currency == "GBp" || quote.currency.uppercased() == "GBX" {
            return Price(gbp: quote.price / 100, sourceCurrency: "GBP", sourceName: "Yahoo Finance", quoteTimestamp: quote.timestamp, marketStatus: quote.marketStatus)
        }
        if quote.currency.uppercased() == "GBP" {
            return Price(gbp: quote.price, sourceCurrency: "GBP", sourceName: "Yahoo Finance", quoteTimestamp: quote.timestamp, marketStatus: quote.marketStatus)
        }

        let fxSymbol = quote.currency.uppercased() + "GBP=X"
        let fx = try await fetchYahooQuote(symbol: fxSymbol)
        guard fx.price > 0 else { throw PriceError.unsupportedCurrency(quote.currency) }

        return Price(gbp: quote.price * fx.price, sourceCurrency: quote.currency, sourceName: "Yahoo Finance", quoteTimestamp: quote.timestamp, marketStatus: quote.marketStatus)
    }

    private func fetchYahooQuoteByName(_ name: String) async throws -> (price: Double, currency: String, timestamp: Date, marketStatus: String) {
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v1/finance/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: name.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "quotesCount", value: "10"),
            URLQueryItem(name: "newsCount", value: "0")
        ]
        guard let url = components?.url else { throw PriceError.invalidSymbol }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 Portfolio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let quotes = root["quotes"] as? [[String: Any]] else {
            throw PriceError.noQuote
        }

        let candidates = quotes.filter { item in
            let type = (item["quoteType"] as? String)?.uppercased() ?? ""
            return (type == "EQUITY" || type == "ETF") && (item["symbol"] as? String) != nil
        }
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().filter { $0.isLetter || $0.isNumber }
        let ordered = candidates.sorted { lhs, rhs in
            func score(_ item: [String: Any]) -> Int {
                let names = [item["longname"] as? String, item["shortname"] as? String]
                    .compactMap { $0 }
                return names.contains {
                    $0.lowercased().filter { $0.isLetter || $0.isNumber } == normalizedName
                } ? 0 : 1
            }
            return score(lhs) < score(rhs)
        }

        for candidate in ordered.prefix(5) {
            guard let candidateSymbol = candidate["symbol"] as? String else { continue }
            if let quote = try? await fetchYahooQuote(symbol: candidateSymbol), quote.price > 0 {
                return quote
            }
        }
        throw PriceError.noQuote
    }

    // Vanguard's UK OEIC is not exchange-traded, so its published NAV is used
    // instead of trying to request an intraday Yahoo Finance quote.
    private func fetchVanguardGlobalAllCapNAV() async throws -> Double {
        let urlString = "https://www.vanguard.co.uk/professional/product/fund/equity/8617/ftse-global-all-cap-index-fund-gbp-acc"
        guard let url = URL(string: urlString) else { throw PriceError.invalidResponse }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PriceError.noQuote
        }
        guard let html = String(data: data, encoding: .utf8) else {
            throw PriceError.invalidResponse
        }

        // Vanguard renders the published NAV in the Prices section. Strip markup
        // before extracting the GBP amount so minor HTML tag changes are tolerated.
        let withoutScripts = html.replacingOccurrences(
            of: "(?is)<script[^>]*>.*?</script>",
            with: " ",
            options: .regularExpression
        )
        let text = withoutScripts
            .replacingOccurrences(of: "(?s)<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&pound;|&#163;|&#xA3;", with: "£", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;|&#160;", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)

        guard let labelRange = text.range(of: "NAV Price (GBP)", options: [.caseInsensitive]) else {
            throw PriceError.noQuote
        }

        let followingText = String(text[labelRange.upperBound...].prefix(240))
        let pattern = "£\\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\\.[0-9]+)?|[0-9]+(?:\\.[0-9]+)?)"
        guard
            let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: followingText, range: NSRange(followingText.startIndex..., in: followingText)),
            let valueRange = Range(match.range(at: 1), in: followingText)
        else {
            throw PriceError.noQuote
        }

        let value = followingText[valueRange].replacingOccurrences(of: ",", with: "")
        guard let nav = Double(value), nav > 0 else { throw PriceError.invalidResponse }
        return nav
    }

    private func fetchYahooQuote(symbol: String) async throws -> (price: Double, currency: String, timestamp: Date, marketStatus: String) {
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol)")
        components?.queryItems = [
            URLQueryItem(name: "range", value: "1d"),
            URLQueryItem(name: "interval", value: "1m"),
            URLQueryItem(name: "includePrePost", value: "true"),
            // A unique query value prevents an intermediary cache from serving
            // an older chart response when the app explicitly refreshes prices.
            URLQueryItem(name: "_", value: String(Int(Date().timeIntervalSince1970)))
        ]
        guard let url = components?.url else { throw PriceError.invalidSymbol }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Mozilla/5.0 Portfolio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache, no-store, max-age=0", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PriceError.noQuote
        }

        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let chart = root["chart"] as? [String: Any],
            let results = chart["result"] as? [[String: Any]],
            let result = results.first,
            let meta = result["meta"] as? [String: Any],
            let currency = meta["currency"] as? String
        else {
            throw PriceError.noQuote
        }

        // Yahoo's chart endpoint includes pre/post-market candles when
        // includePrePost=true. Use Yahoo's exchange-local trading-period
        // timestamps to decide which session's prices are eligible:
        // regular-session prices while the exchange is open; extended-hours
        // prices while it is closed. Fall back safely if Yahoo omits periods.
        struct TradingPeriod {
            let start: Double
            let end: Double

            func contains(_ timestamp: Double) -> Bool {
                timestamp >= start && timestamp < end
            }
        }

        func tradingPeriod(_ name: String) -> TradingPeriod? {
            guard
                let periods = meta["currentTradingPeriod"] as? [String: Any],
                let value = periods[name] as? [String: Any],
                let start = (value["start"] as? NSNumber)?.doubleValue,
                let end = (value["end"] as? NSNumber)?.doubleValue,
                start > 0, end > start
            else { return nil }
            return TradingPeriod(start: start, end: end)
        }

        let prePeriod = tradingPeriod("pre")
        let regularPeriod = tradingPeriod("regular")
        let postPeriod = tradingPeriod("post")
        let hasTradingPeriods = prePeriod != nil || regularPeriod != nil || postPeriod != nil
        let now = Date().timeIntervalSince1970
        let regularSessionIsOpen = regularPeriod?.contains(now) ?? false

        var regularCandidates: [(price: Double, time: Double)] = []
        var extendedCandidates: [(price: Double, time: Double)] = []
        var allCandleCandidates: [(price: Double, time: Double)] = []

        if let price = (meta["regularMarketPrice"] as? NSNumber)?.doubleValue,
           price > 0,
           let time = (meta["regularMarketTime"] as? NSNumber)?.doubleValue,
           time > 0 {
            regularCandidates.append((price, time))
        }

        for (priceKey, timeKey) in [("preMarketPrice", "preMarketTime"), ("postMarketPrice", "postMarketTime")] {
            if let price = (meta[priceKey] as? NSNumber)?.doubleValue,
               price > 0,
               let time = (meta[timeKey] as? NSNumber)?.doubleValue,
               time > 0 {
                extendedCandidates.append((price, time))
            }
        }

        if let timestamps = result["timestamp"] as? [NSNumber],
           let indicators = result["indicators"] as? [String: Any],
           let quoteGroups = indicators["quote"] as? [[String: Any]],
           let firstQuote = quoteGroups.first,
           let closes = firstQuote["close"] as? [Any] {
            for index in closes.indices {
                guard index < timestamps.count,
                      let close = closes[index] as? NSNumber,
                      close.doubleValue > 0 else { continue }

                let timestamp = timestamps[index].doubleValue
                let candidate = (price: close.doubleValue, time: timestamp)
                allCandleCandidates.append(candidate)

                if let regularPeriod, regularPeriod.contains(timestamp) {
                    regularCandidates.append(candidate)
                } else if prePeriod?.contains(timestamp) == true || postPeriod?.contains(timestamp) == true {
                    extendedCandidates.append(candidate)
                }
            }
        }

        let selectedCandidates: [(price: Double, time: Double)]
        if hasTradingPeriods {
            if regularSessionIsOpen {
                // Ignore pre/post quotes during the regular session, even if
                // Yahoo reports a later or stale extended-hours timestamp.
                selectedCandidates = regularCandidates
            } else {
                // When closed, compare regular and extended-hours candidates
                // together. An extended-hours quote can be older than today's
                // regular close, so preferring that category unconditionally
                // can leave the app displaying a stale price.
                selectedCandidates = regularCandidates + extendedCandidates
            }
        } else {
            // Compatibility fallback for symbols for which Yahoo omits the
            // currentTradingPeriod metadata.
            selectedCandidates = regularCandidates + extendedCandidates + allCandleCandidates
        }

        guard let latest = selectedCandidates.max(by: { $0.time < $1.time }) else {
            throw PriceError.noQuote
        }
        let marketStatus: String
        if regularSessionIsOpen {
            marketStatus = "Market open"
        } else if prePeriod?.contains(latest.time) == true || postPeriod?.contains(latest.time) == true {
            marketStatus = "Extended hours"
        } else {
            marketStatus = "Market closed"
        }
        return (latest.price, currency, Date(timeIntervalSince1970: latest.time), marketStatus)
    }
}
