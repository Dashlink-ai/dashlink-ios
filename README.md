# Dashlink iOS SDK

Receive App Dynamic Links in an iOS app. Routing (opening the installed app from `https://yourbrand.dshl.in/Ab12Cd`) is a Universal Link and does **not** require this SDK. Recovering the original content after an App Store install **does**.

```swift
DynamicLinks.configure(apiKey: "dlk_sdk_…")
DynamicLinks.shared.handleUniversalLink(url) { link, error in
    link?.appUrl  // plus utm*, isDeferred, clickId
}

// first launch after install:
DynamicLinks.shared.performDeferredCheckIfNeeded { link, error in
    // pasteboard recovery
}
```

## Install

### Swift Package Manager

```swift
.package(url: "https://github.com/dashlink/dashlink-ios.git", from: "1.0.0")
```

Add the `Dashlink` product to your app target.

### CocoaPods

```ruby
pod 'Dashlink', '~> 1.0.0'
```

## Association (required, SDK or not)

Dashlink already hosts the Apple app site association file on the Dynamic Link domain. The app must still declare that **host**:

```
applinks:yourbrand.dshl.in
```

Without Associated Domains, Safari never hands the tap to the app. The SDK cannot invent OS intercept. After adding the entitlement, delete and reinstall so iOS refetches the association file.

## API key (required)

JSON resolve that writes tracking requires a **Dynamic Link** API key. REST keys (`dlk_live_`) are rejected.

1. Settings → API Keys → Type **Dynamic Link**.
2. Copy the `dlk_sdk_…` key once and call `DynamicLinks.configure(apiKey:)` before `handleUniversalLink` / `performDeferredCheckIfNeeded`.
3. The SDK sends it as `X-API-Key` (header only). A leaked IPA key can hit that org’s resolve URL; it cannot call the dashboard REST API.

## What the SDK does

| Path | Behaviour |
|---|---|
| Installed tap (Universal Link) | JSON-resolves the short URL (`deferred=0`, `match=direct`), returns `appUrl`, analytics `app_open`. |
| First open after App Store install | Reads the pasteboard (short URL + `dl_cid` copied by the store interstitial), JSON-resolves (`deferred=1`, `match=pasteboard`), navigates, analytics `deferred_open` **joined to that `click_id`**. Empty / foreign pasteboard → `deferred_miss`, consumed once. |
| Later launches | Deferred is not re-run. |

iOS 14+ may show a **paste permission banner** on first open. That is expected. Set `DashlinkPasteboardRetrievalEnabled` to `NO` in Info.plist to skip pasteboard (deferred then cannot run). Default is YES.

See [Deferred deep linking](docs/deferred-deep-linking.md) and [Tracking](docs/tracking.md).

## Sample

[`Sample/`](Sample/) documents the live-tap and deferred acceptance path.

## Docs

- [Getting started](docs/getting-started.md)
- [Deferred deep linking](docs/deferred-deep-linking.md)
- [Tracking](docs/tracking.md)

This is not an MMP. There is no SKAdNetwork, no probabilistic fingerprinting, and no paid-install attribution.
