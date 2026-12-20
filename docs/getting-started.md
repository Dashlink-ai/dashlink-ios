# Getting started

> Canonical documentation: [iOS SDK on Dashlink Docs](https://docs.dashlink.ai/guides/app-dynamic-links/ios).

## 1. Create a Dynamic Link API key and configure

In Dashlink: Settings → API Keys → Type **Dynamic Link**. Copy the `dlk_sdk_…` key (shown once).

Call `DynamicLinks.configure` before any resolve. REST keys (`dlk_live_`) are rejected.

```swift
DynamicLinks.configure(apiKey: "dlk_sdk_…")
```

## 2. Add the package

Xcode → File → Add Package Dependencies → `https://github.com/Dashlink-ai/dashlink-ios.git` from `1.2.0`.

Or in `Package.swift`:

```swift
.package(url: "https://github.com/Dashlink-ai/dashlink-ios.git", from: "1.2.0")
```

CocoaPods (from Git tag): `pod 'Dashlink', :git => 'https://github.com/Dashlink-ai/dashlink-ios.git', :tag => '1.2.0'`.

## 3. Declare the Dynamic Link host

Associated Domains must include `applinks:` plus the **Dynamic Link domain** (`demo.dshl.in` — that is `{subdomain}.dshl.in`), not only the marketing site (`example.com`).

```
applinks:demo.dshl.in
```

Dashlink mirrors the AASA file onto that host with `paths: *`. iOS still has to claim the host. Delete and reinstall after changing entitlements.

## 4. Receive Universal Links

```swift
func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
) -> Bool {
    guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
          let url = userActivity.webpageURL else { return false }
    DynamicLinks.configure(apiKey: "dlk_sdk_…")
    DynamicLinks.shared.dynamicLinkHosts = ["demo.dshl.in"]
    DynamicLinks.shared.handleUniversalLink(url) { link, error in
        guard let appUrl = link?.appUrl else { return }
        // Route to the screen for appUrl
    }
    return true
}
```

Scene-based apps use `scene(_:continue:)` with the same `webpageURL`.

## 5. First-open deferred check

Call once at launch:

```swift
DynamicLinks.shared.performDeferredCheckIfNeeded { link, error in
    // navigate if link?.appUrl != nil
}
```

**Order matters on iOS:** call `handleUniversalLink` before `performDeferredCheckIfNeeded`. If the app was opened by a Universal Link and the deferred check runs first, the SDK can't tell that launch came from a link and may report it as a `deferred_miss`.

## 6. Decide whether you need the SDK

- **Routing only** (app already installed, host declared): the OS delivers `https://demo.dshl.in/Ab12Cd`. Parse it or call `GET /Ab12Cd?format=json&platform=ios` with `X-API-Key: dlk_sdk_…`.
- **Deferred + joinable tracking**: keep the SDK. First open after App Store install reads the pasteboard, navigates to `appUrl`, and publishes `deferred_open` with the same `click_id` as the store tap.

Without the SDK, a fresh install opens on the home screen and the store tap cannot be joined to first open.
