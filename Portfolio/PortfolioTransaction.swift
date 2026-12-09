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
    var importSource: String? = nil
    var importID: String? = nil

    init(holdingSymbol: String, holdingName: String, type: String, date: Date = .now,
         units: Double = 0, unitPrice: Double = 0, fee: Double = 0,
         cashAmount: Double = 0, realisedProfitLoss: Double = 0, notes: String = "",
         importSource: String? = nil, importID: String? = nil) {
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
        self.importSource = importSource
        self.importID = importID
    }

    var grossValue: Double {
        if type != "Buy" && type != "Sell" { return cashAmount }
        return units * unitPrice
    }
}
