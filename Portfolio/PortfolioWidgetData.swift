import Foundation

/// Shared data contract between the Portfolio app and its Home Screen widget.
enum PortfolioWidgetDataStore {
    static let appGroup = "group.com.seantrain.Portfolio"
    private static let totalKey = "portfolio.widget.totalValue"
    private static let dailyChangeKey = "portfolio.widget.dailyChange"
    private static let dailyPercentKey = "portfolio.widget.dailyChangePercent"
    private static let updatedAtKey = "portfolio.widget.updatedAt"
    private static let appLockEnabledKey = "portfolio.widget.appLockEnabled"

    static func setAppLockEnabled(_ enabled: Bool) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return }
        defaults.set(enabled, forKey: appLockEnabledKey)
    }

    static func save(totalValue: Double, dailyChange: Double?, dailyChangePercent: Double?, updatedAt: Date = .now) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return }
        defaults.set(totalValue, forKey: totalKey)
        defaults.set(dailyChange, forKey: dailyChangeKey)
        defaults.set(dailyChangePercent, forKey: dailyPercentKey)
        defaults.set(updatedAt, forKey: updatedAtKey)
    }

    static func load() -> (totalValue: Double, dailyChange: Double?, dailyChangePercent: Double?, updatedAt: Date?, isAppLockEnabled: Bool) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return (0, nil, nil, nil, false) }
        return (defaults.double(forKey: totalKey),
                defaults.object(forKey: dailyChangeKey) as? Double,
                defaults.object(forKey: dailyPercentKey) as? Double,
                defaults.object(forKey: updatedAtKey) as? Date,
                defaults.bool(forKey: appLockEnabledKey))
    }
}
