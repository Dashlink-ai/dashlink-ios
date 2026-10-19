# Changelog

## Unreleased

- **Breaking:** `DynamicLinks.configure(apiKey:)` is required before `handleUniversalLink` / `performDeferredCheckIfNeeded`. Use a Dynamic Link key (`dlk_sdk_…`). REST keys are rejected. JSON resolve sends `X-API-Key`.

## 1.0.0

- `DynamicLinks.shared.handleUniversalLink` JSON-resolves live Universal Link taps (`app_open`).
- `performDeferredCheckIfNeeded` pasteboard first-open recovery (`deferred_open` joined by `click_id`).
- `DashlinkPasteboardRetrievalEnabled` (default YES); documents the iOS 14 paste banner.
- Consume-once deferred flag; empty/foreign pasteboard is a miss.
- SPM + CocoaPods spec, sample app, and docs.
