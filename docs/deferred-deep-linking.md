# Deferred deep linking (iOS)

When the app is missing, Dashlink shows a store interstitial that **copies** the short URL (with `dl_cid`) to the pasteboard, then opens the App Store.

On **first open after install** the SDK:

1. Reads `UIPasteboard.general` once per install if `DashlinkPasteboardRetrievalEnabled` is not `NO`, and only when the pasteboard reports it holds text or a URL.
2. Accepts the value only when it looks like this app’s Dynamic Link host.
3. JSON-resolves `GET {short}?format=json&platform=ios&deferred=1&match=pasteboard&click_id=…&sdk=ios&sdk_version=1.2.0&first_open=1` with `X-API-Key: dlk_sdk_…`. A 401 means the key is missing, not a Dynamic Link key, revoked, or bound to another organization — no `deferred_open` is published.
4. Returns `PendingDynamicLink` (`appUrl`, UTMs, `isDeferred=true`, `clickId`).
5. Only after that resolve succeeds, **clears** the pasteboard value (if it still holds the link that was read) and marks deferred consumed so a later launch does not re-fire.

## Retries

The SDK keeps the Dashlink URL it read (with its click id) until the resolve settles:

- **2xx:** success. The link is returned, the pasteboard is cleared and the check is consumed.
- **A 4xx other than 408 or 429** (for example 401 or 404): permanent. The check is consumed and not retried; the completion gets the error.
- **408, 429, 5xx, timeouts and network errors:** retryable. Nothing is consumed or cleared; the completion gets `(nil, error)` and the check runs again on the next launch with the saved URL, without reading the pasteboard again.

Each launch's check counts as one attempt, counted before the request. After 3 attempts, or 72 hours after the first attempt, whichever comes first, the check is consumed and the saved state is cleared. A second call while a check is running returns `(nil, nil)` straight away.

**Order matters on iOS:** call `handleUniversalLink` before `performDeferredCheckIfNeeded`. If the app was opened by a Universal Link and the deferred check runs first, the SDK can't tell that launch came from a link and may report it as a `deferred_miss`.

## Paste banner (iOS 14+)

Reading the pasteboard can show the system “Allow Paste” banner once. This is the same class of prompt Firebase Dynamic Links documented. It is expected. Users who deny paste cannot recover the pending link; the SDK reports a miss (see below) and still consumes the check, so there is no second prompt.

Disable with Info.plist:

```xml
<key>DashlinkPasteboardRetrievalEnabled</key>
<false/>
```

Default is YES. Turning this off means deferred cannot run.

## Consume-once

`UserDefaults` key `ai.dashlink.sdk.deferredChecked`. Clearing app data re-runs recovery. Reinstall is a new container, so first open after reinstall checks again.

## Misses

An empty pasteboard, denied paste, foreign text, or a URL that is not this app’s Dynamic Link host is a miss. Deferred is marked consumed, the completion gets `(nil, nil)`, and the SDK sends exactly one miss report so the dashboard can count it as `deferred_miss`:

```
POST https://{first Dynamic Link host, else dshl.in}/_dl/deferred-miss?platform=ios&reason=pasteboard_empty&sdk=ios&sdk_version=1.2.0
X-API-Key: dlk_sdk_…
```

There is no request body. The report carries no `click_id` and no device identifiers. It is fire-and-forget (the edge answers `204`) and is not retried. It is sent at most once per install, and never on a later launch, when `DashlinkPasteboardRetrievalEnabled` is `NO`, when a Universal Link was handled before the deferred check, or for a Dashlink URL that is still retrying or hit the retry cap. With several Dynamic Link hosts configured, the report goes to the first one in sorted order.

## What this is not

v1 is deterministic only (pasteboard). There is no IP/UA fingerprint and no “weak match.” If the interstitial never copied, or the user overwrote the clipboard, recovery cannot invent the destination.
