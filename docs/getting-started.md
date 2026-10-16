# Getting started

## 1. Add the package

Xcode → File → Add Package Dependencies → `https://github.com/dashlink/dashlink-ios.git` from `1.0.0`.

Or in `Package.swift`:

```swift
.package(url: "https://github.com/dashlink/dashlink-ios.git", from: "1.0.0")
```

CocoaPods: `pod 'Dashlink', '~> 1.0.0'`.

## 2. Declare the Dynamic Link host

Associated Domains must include `applinks:` plus the **Dynamic Link domain**, not only the marketing site.

```
applinks:jn.dshl.in
```

Dashlink mirrors the AASA file onto that host with `paths: *`. iOS still has to claim the host. Delete and reinstall after changing entitlements.

## 3. Receive Universal Links

```swift
func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
) -> Bool {
    guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
          let url = userActivity.webpageURL else { return false }
    DynamicLinks.shared.dynamicLinkHosts = ["jn.dshl.in"]
    DynamicLinks.shared.handleUniversalLink(url) { link, error in
        guard let appUrl = link?.appUrl else { return }
        // Route to the screen for appUrl
    }
    return true
}
```

Scene-based apps use `scene(_:continue:)` with the same `webpageURL`.

## 4. First-open deferred check

Call once at launch:

```swift
DynamicLinks.shared.performDeferredCheckIfNeeded { link, error in
    // navigate if link?.appUrl != nil
}
```

## 5. Decide whether you need the SDK

- **Routing only** (app already installed, host declared): the OS delivers `https://jn.dshl.in/GQo0e6`. Parse it or call `GET /GQo0e6?format=json&platform=ios`.
- **Deferred + joinable tracking**: keep the SDK. First open after App Store install reads the pasteboard, navigates to `appUrl`, and publishes `deferred_open` with the same `click_id` as the store tap.

Without the SDK, a fresh install opens on the home screen and the store tap cannot be joined to first open.
