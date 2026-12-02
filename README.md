# Portfolio

A local-first iOS app for tracking investments, savings, property, pensions and overall net worth. Built with SwiftUI and SwiftData.

<p align="center">
  <img src="Portfolio/Assets.xcassets/AppIcon.appiconset/AppIcon.svg" width="160" alt="Portfolio app icon: white P combined with a green pound symbol on black">
</p>

## Main features

### Overview and performance
- See total net worth and liquid assets at a glance, with a breakdown across each portfolio section.
- Track portfolio value over time using historical snapshots and interactive charts.
- Choose chart ranges and reorder overview cards to prioritise the information you want to see.
- Hide balances and protect access with Face ID or the device passcode.

### Investments
- Separate Stocks (GIA), Stocks ISA and Crypto portfolios.
- Organise holdings into custom folders; reorder folders and holdings with drag-and-drop.
- View current value, cost basis, profit/loss and percentage return.
- Sort holdings by name, value, percentage gain or total profit.
- Track dividends, review payment history and explore the selectable monthly dividend calendar.
- Refresh supported market prices and view historical performance.

### Cash and savings
- Organise cash and savings accounts into folders.
- Track balances, interest rates, maturity dates and regular-saver deposits.
- Calculate interest using monthly or maturity-date methods, including regular-saver calculations.
- Record debt accounts and monitor cash history.

### Property and vehicles
- Track property, vehicles and other assets in category folders.
- Calculate equity after outstanding mortgage or vehicle finance balances.
- Record dated mortgage and vehicle payments and retain a payment history.
- Keep payment records separate from outstanding debt balances, allowing for interest and principal differences.

### Pensions
- Add and manage multiple pension accounts individually.
- View individual pension values and the combined pension total.
- Include pension assets in net worth while keeping them separate from liquid assets.

### Trading 212
- Import account history from Trading 212 CSV exports.
- Optionally connect the read-only Trading 212 Public API to sync supported positions and history.
- Store API credentials securely in the iOS Keychain.

### Privacy and data
- Portfolio data is stored locally on the device using SwiftData.
- Hide sensitive balances and protect the app with device authentication.
- The widget respects the app's privacy-lock setting.
- No account is required to use the app.

## Screenshots

The iOS build workflow captures a screenshot of the app running in the iPhone simulator and publishes it as a **Portfolio-screenshots** artifact.

1. Open the [latest iOS build](https://github.com/seantrain/Portfolio/actions/workflows/ios-build.yml).
2. Select the latest successful run.
3. Download **Portfolio-screenshots** from the Artifacts section to view the simulator screenshot.

## Development

1. Clone this repository.
2. Open `Portfolio.xcodeproj` in Xcode.
3. Select the `Portfolio` scheme and an iOS simulator or connected iPhone.
4. Build and run the app.

GitHub Actions builds the app for the iOS Simulator and physical iPhones, and publishes an unsigned IPA artifact for sideloading.

## Trading 212 import

- Import a Trading 212 CSV export from Menu → History → Export. For best results, export the full available history and include orders, transactions and dividends.
- Or connect the read-only Trading 212 Public API for current open positions, orders, dividends and account transactions. API credentials are stored in the iPhone Keychain and are not part of this repository.
- The Public API is currently available only for Invest and Stocks & Shares ISA accounts. The app currently expects a GBP primary account currency.
- Imported history is tagged with its source and a stable import identifier to avoid importing the same records twice. API sync updates open positions from the API and imports history as records without applying those trades a second time to the position quantities.

## Install on your iPhone (Sideloadly)

The GitHub Actions workflow automatically builds an **unsigned iPhone IPA**. Download the latest successful build and use Sideloadly to sign and install it with your Apple Account. You do not need Xcode or a paid Apple Developer membership.

### 1. Download the latest IPA

1. Open the repository's [Actions page](https://github.com/seantrain/Portfolio/actions).
2. Select the most recent **successful** run of **iOS build** (look for the green checkmark). Do not use a queued, in-progress or failed run.
3. Scroll to the **Artifacts** section at the bottom of the run summary.
4. Download **Portfolio-unsigned-ipa**.
5. Extract the downloaded ZIP file. Inside it you should find `Portfolio-unsigned.ipa`.

If the run has no artifact, the build did not complete the IPA packaging/upload steps. Open a successful run instead.

### 2. Install Sideloadly

1. Download and install Sideloadly from the [official Sideloadly website](https://sideloadly.io/).
2. Connect your iPhone to your Mac or Windows PC with a USB cable and unlock the phone.
3. If prompted on the iPhone, tap **Trust This Computer** and enter your passcode.
4. Open Sideloadly. Your connected iPhone should appear in the device list.

### 3. Sign and install the IPA

1. Drag `Portfolio-unsigned.ipa` into Sideloadly's IPA field (or use the file picker).
2. Enter your Apple Account email address in Sideloadly's Apple ID field.
3. Click **Start** and complete any Apple Account authentication prompts.
4. Wait for Sideloadly to finish installing the app, then look for **Portfolio** on your iPhone.

The GitHub Actions IPA is intentionally unsigned; Sideloadly signs it for your device during installation. Only download Sideloadly from its official website, and never share your Apple Account password with anyone.

### 4. Trust the developer and enable Developer Mode

If iOS says the developer is not trusted:

1. On your iPhone, open **Settings → General → VPN & Device Management**.
2. Under **Developer App**, select the Apple Account profile used to sign the app.
3. Tap **Trust** and confirm.

If iOS requires Developer Mode, open **Settings → Privacy & Security → Developer Mode**, turn it on, and follow the restart and confirmation prompts.

### Important: free Apple Account signing expires

With a free Apple Account, the app's provisioning profile typically expires after **7 days**. When Portfolio stops opening, connect your iPhone to the computer and use Sideloadly to install the IPA again. You can reuse the same IPA if you do not need a newer app build. A paid Apple Developer membership provides a longer signing period.

Downloading a new GitHub Actions artifact does not update the app automatically. To update Portfolio, install the new IPA through Sideloadly. Updating the existing app should preserve its local portfolio data; uninstalling it can remove that data.
