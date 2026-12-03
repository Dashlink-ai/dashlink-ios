# Deferred deep linking (iOS)

When the app is missing, Dashlink shows a store interstitial that **copies** the short URL (with `dl_cid`) to the pasteboard, then opens the App Store.

On **first open after install** the SDK:

1. Reads `UIPasteboard.general` if `DashlinkPasteboardRetrievalEnabled` is not `NO`.
2. Accepts the value only when it looks like this app’s Dynamic Link host.
3. JSON-resolves `GET {short}?format=json&platform=ios&deferred=1&match=pasteboard&click_id=…&sdk=ios&sdk_version=1.0.1&first_open=1` with `X-API-Key: dlk_sdk_…`. A 401 means the key is missing, not a Dynamic Link key, revoked, or bound to another organization — no `deferred_open` is published.
4. Returns `PendingDynamicLink` (`appUrl`, UTMs, `isDeferred=true`, `clickId`).
5. **Clears** the pasteboard value and marks deferred consumed so a later launch does not re-fire.

If a Universal Link is already in hand (installed tap), handle that path and skip thinking of it as deferred.

## Paste banner (iOS 14+)

Reading the pasteboard can show the system “Allow Paste” banner once. This is the same class of prompt Firebase Dynamic Links documented. It is expected. Users who deny paste cannot recover the pending link; the SDK reports a miss and still consumes the check.

Disable with Info.plist:

```xml
<key>DashlinkPasteboardRetrievalEnabled</key>
<false/>
```

Default is YES. Turning this off means deferred cannot run.

## Consume-once

`UserDefaults` key `ai.dashlink.sdk.deferredChecked`. Clearing app data re-runs recovery. Reinstall is a new container, so first open after reinstall checks again.

## Misses

Empty pasteboard, foreign text, or a URL that is not this app’s Dynamic Link host is a miss. Deferred is still marked consumed. There is no silent home-screen drop that looks like success.

## What this is not

v1 is deterministic only (pasteboard). There is no IP/UA fingerprint and no “weak match.” If the interstitial never copied, or the user overwrote the clipboard, recovery cannot invent the destination.
