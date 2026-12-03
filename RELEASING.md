# Releasing the Dashlink iOS SDK

Checklist for maintainers. Use the **engineering-dashlink** Git identity on release commits.

### GitHub account (public attribution)

Tags, pushes, and **Actions → Run workflow** are attributed to the **GitHub user** that performed the push or dispatch—not the commit author name. On public org repos, use only **`engineering-dashlink`**:

```bash
gh auth switch -h github.com -u engineering-dashlink
gh auth setup-git -h github.com
```

Personal GitHub accounts must not push to `Dashlink-ai/*` SDK/docs repos or trigger org workflows.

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

### CocoaPods (git-based; Trunk read-only for new pods)

As of December 2026, CocoaPods **Trunk does not accept new podspecs**. Document this install line (bump the tag each release):

```ruby
pod 'Dashlink', :git => 'https://github.com/Dashlink-ai/dashlink-ios.git', :tag => '1.0.x'
```

Per release: push a semver tag — workflow **CocoaPods lint** runs `pod lib lint` on tags.

## After publish

- Confirm the GitHub tag and SPM resolution from `https://github.com/Dashlink-ai/dashlink-ios`.
- CocoaPods lint workflow green on the tag.
- Mintlify iOS guide: [docs.dashlink.ai](https://docs.dashlink.ai/guides/app-dynamic-links/ios) — update only if install pins or behavior changed.

## Template for other SDKs

Mirror this file in Android, Flutter, React Native, Unity, and Unreal repos with registry-specific steps (Maven, pub.dev, npm, etc.).