# Releasing the Dashlink iOS SDK

Checklist for maintainers. Use the **engineering-dashlink** Git identity on release commits.

## Before every release

1. Bump `DynamicLinks.sdkVersion`, `Dashlink.podspec` version, README install pins, and `CHANGELOG.md`.
2. Open a PR; ensure **CI** passes:
   - `swift build` / `swift test` with `-warnings-as-errors`
   - `pod lib lint --platforms=ios --swift-version=5.9`
3. Merge to `main`.

## Git tag (Swift Package Manager)

```bash
git checkout main
git pull
git tag -a 1.0.x -m "Release 1.0.x"
git push origin 1.0.x
```

Verify in a blank iOS app: **File → Add Package Dependencies** → `https://github.com/Dashlink-ai/dashlink-ios.git`.

## CocoaPods Trunk

One-time Trunk registration (email: `engineering@dashlink.ai`):

```bash
pod trunk register engineering@dashlink.ai 'Dashlink' --description='Dashlink iOS SDK'
# Click the link in the verification email
pod trunk me   # should show your session
```

Add GitHub secret **`COCOAPODS_TRUNK_TOKEN`** (from `~/.netrc` entry for `trunk.cocoapods.org` after verification).

Per release:

1. Tag on GitHub (`1.0.x`) — or run **Actions → CocoaPods Trunk → Run workflow**.
2. Workflow runs `pod lib lint` and `pod trunk push` on `macos-latest`.

## After publish

- Confirm [CocoaPods](https://cocoapods.org/pods/Dashlink) and GitHub Releases (optional) show the new version.
- Mintlify iOS guide: [docs.dashlink.ai](https://docs.dashlink.ai/guides/app-dynamic-links/ios) — update only if install pins or behavior changed.

## Template for other SDKs

Mirror this file in Android, Flutter, React Native, Unity, and Unreal repos with registry-specific steps (Maven, pub.dev, npm, etc.).