# Dashlink iOS sample

Minimal receiver. Open `SampleApp` in Xcode, set the Associated Domains entitlement to `applinks:yourbrand.dshl.in` (or your `{subdomain}.dshl.in` host), replace `dlk_sdk_REPLACE_ME` with a Dynamic Link API key (Settings → API Keys → Type Dynamic Link), then:

**Live tap:** open `https://yourbrand.dshl.in/{back_half}` with the app installed. Status should show App open and `appUrl`.

**Deferred acceptance:**

1. Delete the app.
2. On the device, tap the staging Dynamic Link. The interstitial copies the short URL (`dl_cid`) to the pasteboard, then opens the App Store. iOS 14+ may show a paste banner on first open.
3. Install this debug build (or TestFlight).
4. First open must land on `appUrl` and analytics must show `deferred_open` for the same `click_id` as the store tap.

`Info.plist` includes `DashlinkPasteboardRetrievalEnabled = YES` (the SDK default).
