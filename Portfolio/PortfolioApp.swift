import SwiftUI
import SwiftData

@main
struct PortfolioApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
        .modelContainer(for: [Holding.self, PortfolioTransaction.self, PortfolioSnapshot.self,
                              CashAccount.self, PropertyAsset.self])
    }
}
