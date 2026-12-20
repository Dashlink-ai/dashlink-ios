# Tracking

The store interstitial / App Store hop is the **click**. SDK JSON resolve is an **outcome on that click** when `click_id` matches, not a second campaign click.

| Event | When | Join |
|---|---|---|
| `store_redirect` / `app_attempt` | Browser path, app missing | Edge mints `click_id`, puts `dl_cid` on the clipboard URL |
| `deferred_open` | First open, pasteboard recovered | Same `click_id` |
| `deferred_miss` | First open, no Dashlink URL on the pasteboard | One `POST /_dl/deferred-miss` per install (`reason=pasteboard_empty`); no `click_id`, so no join |
| `app_open` | Installed tap, JSON resolve | New `click_id` |

JSON query the SDK sends:

- `format=json`
- `platform=ios`
- `deferred=0|1`
- `match=direct|pasteboard`
- `click_id`
- `sdk=ios`
- `sdk_version` (this library: `1.2.0`)
- `first_open=0|1`

Miss report (once per install, fire-and-forget, no body): `POST https://{first Dynamic Link host, else dshl.in}/_dl/deferred-miss?platform=ios&reason=pasteboard_empty&sdk=ios&sdk_version=1.2.0` with `X-API-Key`. No `click_id` and no device identifiers.

JSON resolve sends `X-API-Key` (the Dynamic Link key). Outcomes publish only when that key’s organization matches the shortlink. Replay of the same `click_id` still returns `app_url` but does not publish a second `deferred_open`.

JSON body includes `click_id`, `is_deferred`, `match_type`, UTMs, `app_url`, `outcome`.

Campaign totals should unique-count by `click_id`. Do not add `deferred_open` to click volume.

This SDK is not SKAdNetwork, Branch, or AppsFlyer. It joins a Dashlink tap to first open. Paid-install attribution still needs an MMP.
