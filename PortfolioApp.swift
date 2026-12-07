import SwiftUI
import SwiftData

@main
struct PortfolioApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [Holding.self, PortfolioTransaction.self, PortfolioSnapshot.self,
                              CashAccount.self, CashInterestPayment.self, PropertyAsset.self, AssetPayment.self, PensionBalance.self, PremiumBondPrize.self, DividendPayment.self])
    }
}
