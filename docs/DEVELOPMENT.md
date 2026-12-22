# Development

You need Xcode 16.4 or newer with its command-line tools. Open `Package.swift`; there is no project generator and there are no third-party runtime dependencies. The package builds in Swift 6 language mode for macOS 14 and later. Scripts use `/usr/bin/python3`, and the browser evidence collector needs Node.js 22 or newer.

## Check your work

```sh
swift test --filter ScrollGestureTests   # while you work
./scripts/check.sh                       # before you commit
```

[Testing](TESTING.md) explains what each check covers and what only a live check can show.

## Build a preview

```sh
mkdir -p build
export APP_BUNDLE_PATH="$(mktemp -d "$PWD/build/preview.XXXXXX")/mxlt-utils.app"
./scripts/build.sh
```

This makes a Release build with a hardened ad hoc signature. `CONFIGURATION=debug` adds diagnostics. Without `APP_BUNDLE_PATH` the app goes to `build/mxlt-utils.app`. `./scripts/build-fixture.sh` builds the test fixture and takes `FIXTURE_BUNDLE_PATH`.

Quit any other copy before you launch a preview, because two active copies fight over the same input. An ad hoc build doesn't keep its Accessibility grant from one build to the next. Test Auto-eject with the bundled app: the plain SwiftPM executable lacks the [Apple Events entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events) and [usage description](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription).

### What the build scripts protect

The builders write to a private sibling folder, verify it, then move it into place without overwriting anything that appeared meanwhile. They need an existing physical parent folder and reject symlinks, nested bundles, protected folders and ambiguous destinations.

Only an ad hoc app that the script made before, still beside its hidden marker file, can be rebuilt in place. A failed rebuild rolls back. Anything else needs a new path, and distribution builds always do. Never delete an artifact to get past a guard.

### SDK and metadata

- `Resources/Info.plist` owns the version, build number and deployment target.
- With SDK 26 or later the build passes the real SDK version and the macOS 14 target separately to the linker. Reporting the target as the SDK can put native controls in compatibility mode. Check with `xcrun vtool -show-build`.
- `./scripts/generate-icon.sh` regenerates every icon size from `Resources/AppIcon-source.png`. The results are committed, so normal builds don't need it. The menu bar symbol is drawn separately as a template image.

Build products, caches, test evidence and release artifacts are ignored by Git. Never commit credentials or signing material.

## Workflow

Keep `main` buildable. Make focused, signed commits. Use a short branch for longer work and fast-forward it. Open a pull request when review helps. Don't force-push `main` or move a published tag.

CI runs the same checks on GitHub's `macos-15` image with Xcode 16.4, one build at a time, plus a whitespace check over the whole submitted range. That makes it the check for the oldest supported compiler. It has read-only access to the repository and no signing credentials. The [runner inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md) lists what is installed.
