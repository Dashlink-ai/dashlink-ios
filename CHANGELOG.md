# Changelog

## Unreleased

## 1.2.0

- Phase 2 G3: `DynamicLinks.enableLogging(_:)` (off by default) and `DynamicLinks.logHandler` for SDK diagnostic logs (`logHandler` runs on a background serial queue), plus `DynamicLinks.validateIntegration(completion:)` which returns a `ValidationReport` of integration checks (API key, Dynamic Link hosts, associated domains / apple-app-site-association, server validation) with a status and fix for each.
- Phase 2 G4: `DynamicLinks.createLink(_:completion:)` and `async throws` overload call `POST /api/v1/sdk/create_link` with the configured `dlk_sdk_` key (`X-API-Key`) and a per-call `Idempotency-Key` reused on up to 2 retries (1 s, then 3 s) of network errors and 5xx. `CreateLinkOptions` and `CreatedLink` follow the server contract. `DashlinkError` adds typed cases for 401, 402, 403, 422 and 429 (with parsed `Retry-After`) and `network`; `subscription_required` and other validation codes arrive as `.apiError(status:code:message:)`. `DynamicLinks.setApiBaseUrl(_:)` overrides the API base URL (testing/staging only).
- Docs: `logHandler` runs on a background serial queue; dispatch UI updates to the main queue.

## 1.1.0

- Structured JSON resolve: `PendingDynamicLink` adds `utmTerm`, `utmContent`, `utmId`, `isFirstOpen`, `deepLinkValue`, `params` (custom key/value data, default `[:]`) and `matchConfidence` (`Double?`). The new initializer parameters are appended with defaults, so 1.0.x call sites compile unchanged. The legacy `from(fields:shortUrl:)` parser is kept.
- Nested `params` from the JSON resolve response is preserved; missing fields from an older edge default to `nil`, `[:]` or `false`. Unicode and emoji round-trip through resolve and storage.
- Stored links: `DynamicLinks.shared.firstLink` (first successfully resolved link, written once), `latestLink` (updated on every successful resolve) and `clearStoredLinks()`.
- Upgrade continuity: an install that already completed the deferred check on 1.0.2/1.0.3 keeps `ai.dashlink.sdk.deferredChecked` and does not read the pasteboard or resolve again after upgrading.

## 1.0.3

- Deferred check consumes the pasteboard link only after success. A 4xx other than 408 or 429 is permanent (consumed, not retried). 408, 429, 5xx, timeouts and network errors are retried on the next launch with the saved URL, without reading the pasteboard again, up to 3 attempts or 72 hours from the first attempt. The attempt is counted before the request. A second call while a check runs returns `(nil, nil)`. The pasteboard is pre-checked with `hasStrings` / `hasURLs` before the single read.
- Report deferred misses: when the pasteboard holds no Dashlink URL (empty, denied or other text), the SDK sends one `POST https://{first Dynamic Link host, else dshl.in}/_dl/deferred-miss?platform=ios&reason=pasteboard_empty&sdk=ios&sdk_version=1.0.3` with `X-API-Key` (no body, no `click_id`, no device identifiers). Fire-and-forget, at most once per install. Not sent when pasteboard retrieval is disabled, after a Universal Link was handled, or for a URL that is retrying or hit the cap. The completion still gets `(nil, nil)`.

## 1.0.2

- CI: `macos-latest`, Swift warnings-as-errors, `pod lib lint` for private-repo workflow.

## 1.0.1

- Branded README, corrected GitHub and CocoaPods metadata, Mintlify documentation links.
- CI: Swift warnings-as-errors and CocoaPods `pod lib lint`.

## 1.0.0

- **Breaking:** `DynamicLinks.configure(apiKey:)` is required before `handleUniversalLink` / `performDeferredCheckIfNeeded`. Use a Dynamic Link key (`dlk_sdk_…`). REST keys are rejected. JSON resolve sends `X-API-Key`.

- `DynamicLinks.shared.handleUniversalLink` JSON-resolves live Universal Link taps (`app_open`).
- `performDeferredCheckIfNeeded` pasteboard first-open recovery (`deferred_open` joined by `click_id`).
- `DashlinkPasteboardRetrievalEnabled` (default YES); documents the iOS 14 paste banner.
- Consume-once deferred flag; empty/foreign pasteboard is a miss.
- SPM + CocoaPods spec, sample app, and docs.
