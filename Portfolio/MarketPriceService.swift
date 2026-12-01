import Foundation

struct MarketPriceService {
    struct Price: Sendable {
        let gbp: Double
        let sourceCurrency: String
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

    func priceInGBP(for symbol: String) async throws -> Price {
        let cleaned = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw PriceError.invalidSymbol }

        let quote = try await fetchQuote(symbol: cleaned)
        guard quote.price > 0 else { throw PriceError.noQuote }

        if quote.currency.uppercased() == "GBP" {
            return Price(gbp: quote.price, sourceCurrency: quote.currency)
        }

        let fxSymbol = quote.currency.uppercased() + "GBP=X"
        let fx = try await fetchQuote(symbol: fxSymbol)
        guard fx.price > 0 else { throw PriceError.unsupportedCurrency(quote.currency) }

        return Price(gbp: quote.price * fx.price, sourceCurrency: quote.currency)
    }

    private func fetchQuote(symbol: String) async throws -> (price: Double, currency: String) {
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol)")
        components?.queryItems = [
            URLQueryItem(name: "range", value: "1d"),
            URLQueryItem(name: "interval", value: "1m")
        ]
        guard let url = components?.url else { throw PriceError.invalidSymbol }

        var request = URLRequest(url: url)
        request.setValue("Portfolio-iOS/1.0", forHTTPHeaderField: "User-Agent")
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
            let price = meta["regularMarketPrice"] as? NSNumber,
            let currency = meta["currency"] as? String
        else {
            throw PriceError.noQuote
        }

        return (price.doubleValue, currency)
    }
}
