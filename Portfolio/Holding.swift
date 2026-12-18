import Foundation
import SwiftData

@Model
final class Holding {
    var name: String
    var symbol: String
    var assetType: String
    var units: Double
    var averageBuyPrice: Double
    var currentPrice: Double
    var currency: String
    var updatedAt: Date
    var quoteTimestamp: Date? = nil
    var quoteRetrievedAt: Date? = nil
    var quoteSource: String? = nil
    var lastRefreshAttemptAt: Date? = nil
    var lastRefreshError: String? = nil
    var externalSource: String? = nil
    var externalID: String? = nil
    var accountType: String? = nil
    var platformName: String? = nil
    var manualValue: Double? = nil
    var isaAllowanceAllocated: Double? = nil
    var isaAllowanceTaxYear: Int? = nil

    init(name: String, symbol: String, assetType: String, units: Double,
         averageBuyPrice: Double, currentPrice: Double, currency: String = "GBP",
         externalSource: String? = nil, externalID: String? = nil,
         accountType: String? = nil, platformName: String? = nil) {
        self.name = name
        self.symbol = symbol
        self.assetType = assetType
        self.units = units
        self.averageBuyPrice = averageBuyPrice
        self.currentPrice = currentPrice
        self.currency = currency
        self.updatedAt = .now
        self.externalSource = externalSource
        self.externalID = externalID
        self.accountType = accountType
        self.platformName = platformName
    }

    var isManualValuation: Bool { manualValue != nil || (assetType == "Managed funds" && symbol.isEmpty) }
    var freshnessReferenceDate: Date? { quoteTimestamp ?? quoteRetrievedAt }
    var isQuoteStale: Bool {
        guard let freshnessReferenceDate else { return false }
        let threshold: TimeInterval = assetType == "Crypto" ? 2 * 60 * 60 :
            (quoteSource?.contains("Daily NAV") == true ? 4 * 24 * 60 * 60 : 3 * 24 * 60 * 60)
        return Date.now.timeIntervalSince(freshnessReferenceDate) > threshold
    }

    var marketValue: Double { manualValue ?? units * currentPrice }
    var costBasis: Double { manualValue ?? units * averageBuyPrice }
    var profitLoss: Double { marketValue - costBasis }
    var profitLossPercentage: Double {
        guard costBasis != 0 else { return 0 }
        return profitLoss / costBasis * 100
    }
}
