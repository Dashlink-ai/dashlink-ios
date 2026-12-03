# Releasing the Dashlink iOS SDK

Checklist for maintainers. Use the **engineering-dashlink** Git identity on release commits.

## Before every release

1. Bump `DynamicLinks.sdkVersion`, `Dashlink.podspec` version, README install pins, and `CHANGELOG.md`.
2. Open a PR; ensure **CI** passes:
   - `swift build` / `swift test` with `-warnings-as-errors`
   - `pod lib lint Dashlink.podspec --local --allow-warnings=false`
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

One-time (if not already registered):

```bash
pod trunk register engineering@dashlink.ai 'engineering-dashlink' --description='Dashlink iOS SDK'
# confirm email from CocoaPods
```

Per release (after tag is on GitHub):

```bash
pod spec lint Dashlink.podspec --allow-warnings=false
pod trunk push Dashlink.podspec --allow-warnings=false
```

## After publish

- Confirm [CocoaPods](https://cocoapods.org/pods/Dashlink) and GitHub Releases (optional) show the new version.
- Mintlify iOS guide: [docs.dashlink.ai](https://docs.dashlink.ai/guides/app-dynamic-links/ios) — update only if install pins or behavior changed.

## Template for other SDKs

Mirror this file in Android, Flutter, React Native, Unity, and Unreal repos with registry-specific steps (Maven, pub.dev, npm, etc.).