# Portfolio

A personal, local-first iOS investment portfolio tracker.

## Planned features

- GBP base currency and dark appearance
- Holdings for stocks, ETFs, index funds, crypto, cash and other assets
- Units, average purchase price, current market price and unrealised profit/loss
- Portfolio value, daily movement, performance chart and asset allocation
- Local storage; personal holdings are not committed to this repository

## Development

The app will be built with SwiftUI. Market-data integration, currency conversion, historical performance snapshots and a WidgetKit home-screen widget are planned follow-up milestones.

## Build environment

The source project will target a modern iOS SDK. This repository is intended to use a compatible hosted macOS/Xcode build runner because the developer's local Mac is limited to Xcode 14.2.


## Trading 212 import

- Import a Trading 212 CSV export from Menu → History → Export. For best results, export the full available history and include orders, transactions and dividends.
- Or connect the read-only Trading 212 Public API for current open positions, orders, dividends and account transactions. API credentials are stored in the iPhone Keychain and are not part of this repository.
- The Public API is currently available only for Invest and Stocks & Shares ISA accounts. The app currently expects a GBP primary account currency.
- Imported history is tagged with its source and a stable import identifier to avoid importing the same records twice. API sync updates open positions from the API and imports history as records without applying those trades a second time to the position quantities.
