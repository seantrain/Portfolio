import Foundation
import SwiftData

@Model
final class PortfolioSnapshot {
    var capturedAt: Date
    var totalValue: Double
    var totalCostBasis: Double
    var stocksValue: Double? = nil
    var stocksISAValue: Double? = nil
    var cashValue: Double? = nil
    var cryptoValue: Double? = nil
    var propertyValue: Double? = nil
    var stocksValue: Double? = nil
    var stocksISAValue: Double? = nil
    var cashValue: Double? = nil
    var cryptoValue: Double? = nil
    var propertyValue: Double? = nil

    init(capturedAt: Date = .now, totalValue: Double, totalCostBasis: Double,
         stocksValue: Double? = nil, stocksISAValue: Double? = nil,
         cashValue: Double? = nil, cryptoValue: Double? = nil, propertyValue: Double? = nil) {
        self.capturedAt = capturedAt
        self.totalValue = totalValue
        self.totalCostBasis = totalCostBasis
        self.stocksValue = stocksValue
        self.stocksISAValue = stocksISAValue
        self.cashValue = cashValue
        self.cryptoValue = cryptoValue
        self.propertyValue = propertyValue
        self.stocksValue = stocksValue
        self.stocksISAValue = stocksISAValue
        self.cashValue = cashValue
        self.cryptoValue = cryptoValue
        self.propertyValue = propertyValue
    }

    var profitLoss: Double { totalValue - totalCostBasis }
}
