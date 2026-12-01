import Foundation
import SwiftData

@Model
final class PortfolioTransaction {
    var holdingSymbol: String
    var holdingName: String
    var type: String
    var date: Date
    var units: Double
    var unitPrice: Double
    var fee: Double
    var cashAmount: Double
    var realisedProfitLoss: Double
    var notes: String

    init(holdingSymbol: String, holdingName: String, type: String, date: Date = .now,
         units: Double = 0, unitPrice: Double = 0, fee: Double = 0,
         cashAmount: Double = 0, realisedProfitLoss: Double = 0, notes: String = "") {
        self.holdingSymbol = holdingSymbol
        self.holdingName = holdingName
        self.type = type
        self.date = date
        self.units = units
        self.unitPrice = unitPrice
        self.fee = fee
        self.cashAmount = cashAmount
        self.realisedProfitLoss = realisedProfitLoss
        self.notes = notes
    }

    var grossValue: Double {
        if type == "Dividend" || type == "Fee" { return cashAmount }
        return units * unitPrice
    }
}
