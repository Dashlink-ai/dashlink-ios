<p align="center">
  <a href="https://dashlink.ai">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/dashlink-logo-dark.svg" />
      <img src="assets/dashlink-logo.svg" alt="Dashlink" width="320" />
    </picture>
  </a>
</p>

<h1 align="center">Dashlink iOS SDK</h1>

<p align="center">
  <strong>Deep linking and install attribution for iOS</strong> — Universal Links when the app is installed, deferred deep linking after App Store install, and campaign attribution tied to the original link click.
</p>

<p align="center">
  <a href="https://github.com/Dashlink-ai/dashlink-ios/blob/main/LICENSE">Apache-2.0</a> ·
  iOS 13+ · SPM & CocoaPods ·
  <a href="https://docs.dashlink.ai/guides/app-dynamic-links/ios">Documentation</a>
</p>

---

## Documentation

**Full guide on Dashlink Docs:** [iOS SDK](https://docs.dashlink.ai/guides/app-dynamic-links/ios)

| Topic | Link |
|--------|------|
| App association (AASA, Associated Domains) | [App association](https://docs.dashlink.ai/guides/app-dynamic-links/app-association) |
| Receive & JSON resolve contract | [Receive](https://docs.dashlink.ai/guides/app-dynamic-links/receive) |
| API keys (`dlk_sdk_…`) | [API keys](https://docs.dashlink.ai/guides/api-keys) |
| Sample project | [Sample/](Sample/) on GitHub |

Canonical, in-depth content lives on Mintlify. The [`docs/`](docs/) folder here is a short supplement.

## Requirements

- Xcode 15+ · Swift 5.9+
- **Dynamic Link API key** (`dlk_sdk_…`) — not REST keys (`dlk_live_`)
- **Associated Domains** for your Dynamic Link host (`applinks:{subdomain}.dshl.in`)

## Installation

### Swift Package Manager

**Xcode:** File → Add Package Dependencies →

`https://github.com/Dashlink-ai/dashlink-ios.git` (from **1.2.0**)

Add the **Dashlink** product to your app target.

**Package.swift:**

```swift
.package(url: "https://github.com/Dashlink-ai/dashlink-ios.git", from: "1.2.0")
```

### CocoaPods

CocoaPods **Trunk** no longer accepts new pods (read-only since December 2026). Install from the **Git tag** instead:

```ruby
pod 'Dashlink', :git => 'https://github.com/Dashlink-ai/dashlink-ios.git', :tag => '1.2.0'
```

If the pod is later listed on Trunk (legacy pod), you can use `pod 'Dashlink', '~> 1.2.0'`.

## Quick start

### 1. Configure

```swift
import Dashlink

DynamicLinks.configure(apiKey: "dlk_sdk_…")
DynamicLinks.shared.dynamicLinkHosts = ["yourbrand.dshl.in"]
```

Create the key in the dashboard: **Settings → API Keys → Type Dynamic Link**.

### 2. Deep link routing (installed app)

Handle Universal Links in your app delegate or scene delegate:

```swift
DynamicLinks.shared.handleUniversalLink(url) { link, error in
    guard let appUrl = link?.appUrl else { return }
  // Route in-app to appUrl; use link?.clickId for attribution context
}
```

### 3. Deferred deep linking (first launch after install)

Call once at launch after configure:

```swift
DynamicLinks.shared.performDeferredCheckIfNeeded { link, error in
    guard let appUrl = link?.appUrl else { return }
  // User installed from the store after tapping a Dynamic Link
}
```

**Order matters on iOS:** call `handleUniversalLink` before `performDeferredCheckIfNeeded`. If the app was opened by a Universal Link and the deferred check runs first, the SDK can't tell that launch came from a link and may report it as a `deferred_miss`.

### 4. Platform setup

Declare the Dynamic Link host in **Associated Domains**:

```
applinks:yourbrand.dshl.in
```

Reinstall the app after changing entitlements so iOS refetches the AASA file.

Optional **Info.plist** — disable pasteboard-based deferred deep linking:

```xml
<key>DashlinkPasteboardRetrievalEnabled</key>
<false/>
```

Default is `YES`. iOS 14+ may show an Allow Paste prompt on first open when deferred deep linking runs.

## Diagnostics logging

```swift
DynamicLinks.enableLogging(.debug)
DynamicLinks.logHandler = { level, line in
    // Runs on a background serial queue, not the main thread.
    DispatchQueue.main.async {
        // Update UI here
    }
}
```

`logHandler` is invoked on a dedicated background serial queue (`com.dashlink.sdk.logHandler`), so a slow handler cannot stall link resolve. Dispatch any UI updates made inside the handler to the main queue. Log lines never contain the full API key.

## What the SDK does

| Scenario | Deep linking | Attribution |
|----------|--------------|-------------|
| App installed, user taps Dynamic Link | Universal Link → `handleUniversalLink` → in-app `appUrl` (`app_open`) | New `click_id` on resolve |
| App not installed → App Store → **first open** | Deferred deep link via pasteboard → `performDeferredCheckIfNeeded` | **`click_id` matches store tap** (`deferred_open`) |
| First open, resolve fails with 408, 429, 5xx or a network error | Pasteboard and check kept; completion gets the error; next launch retries the saved URL (up to 3 attempts or 72 hours) | — |
| First open, no Dashlink URL on the pasteboard (empty, denied or other text) | Completion gets `(nil, nil)` | One miss report per install (`deferred_miss`, no `click_id`) |
| Later launches | No repeated deferred check | — |

Routing from an installed app is primarily **Universal Links + Associated Domains**; the SDK adds JSON resolve, in-app destination, and measurement.

This is **not** an MMP: no SKAdNetwork integration, no probabilistic fingerprinting, no paid-install attribution product.

Event names and analytics join rules: [iOS SDK docs](https://docs.dashlink.ai/guides/app-dynamic-links/ios#tracking).

## Support

- Email: [support@dashlink.ai](mailto:support@dashlink.ai)
- [CHANGELOG](CHANGELOG.md)