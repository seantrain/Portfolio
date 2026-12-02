# Portfolio

A local-first iOS portfolio tracker built with SwiftUI.

## Features

- Track stocks, ETFs, funds, cryptocurrency, cash, property, vehicles and other assets.
- Separate Stocks, Stocks ISA, Cash, Crypto, Property, Pension and Overview sections.
- Monitor portfolio value, gains and losses, dividends, savings interest and asset allocation.
- View historical portfolio snapshots and section-level performance charts.
- Import Trading 212 account history using CSV exports or the read-only Public API.
- Store portfolio data locally on the device. API credentials are stored in the iOS Keychain.

## Development

1. Clone this repository.
2. Open `Portfolio.xcodeproj` in Xcode.
3. Select the `Portfolio` scheme and an iOS simulator or connected iPhone.
4. Build and run the app.

The GitHub Actions workflow builds the app for the iOS Simulator and physical iPhones, and publishes an unsigned IPA artifact for sideloading.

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
