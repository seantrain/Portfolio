import Foundation
import SwiftData

@Model
final class PortfolioSnapshot {
    var capturedAt: Date
    var totalValue: Double
    var totalCostBasis: Double

    init(capturedAt: Date = .now, totalValue: Double, totalCostBasis: Double) {
        self.capturedAt = capturedAt
        self.totalValue = totalValue
        self.totalCostBasis = totalCostBasis
    }

    var profitLoss: Double { totalValue - totalCostBasis }
}
