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

    init(name: String, symbol: String, assetType: String, units: Double,
         averageBuyPrice: Double, currentPrice: Double, currency: String = "GBP") {
        self.name = name
        self.symbol = symbol
        self.assetType = assetType
        self.units = units
        self.averageBuyPrice = averageBuyPrice
        self.currentPrice = currentPrice
        self.currency = currency
        self.updatedAt = .now
    }

    var marketValue: Double { units * currentPrice }
    var costBasis: Double { units * averageBuyPrice }
    var profitLoss: Double { marketValue - costBasis }
    var profitLossPercentage: Double {
        guard costBasis != 0 else { return 0 }
        return profitLoss / costBasis * 100
    }
}
