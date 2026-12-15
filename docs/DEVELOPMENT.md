# Development

Open `Package.swift` with Xcode 16.4 or newer and its command-line tools. The Swift 5 package targets macOS 14 and uses no third-party runtime dependencies. Building bundles uses macOS command-line tools and `/usr/bin/python3`. The browser evidence collector needs Node.js 22 or newer.

Use a new physical directory for each preview. Verify it before launching in an isolated session without another active monitor.

```sh
set -e
swift test
swift test -c release
mkdir -p build
export APP_BUNDLE_PATH="$(mktemp -d "$PWD/build/preview.XXXXXX")/mxlt-utils.app"
CODE_SIGN_IDENTITY=- ./scripts/build.sh
codesign --verify --deep --strict "$APP_BUNDLE_PATH"
plutil -lint "$APP_BUNDLE_PATH/Contents/Info.plist"
lipo -archs "$APP_BUNDLE_PATH/Contents/MacOS/MxltUtils"
```

`Resources/Info.plist` owns version and deployment metadata. The bundle script compiles Release by default, includes license and provenance, and applies a hardened ad hoc signature for development. Use `CONFIGURATION=debug` for diagnostics. The default outputs are `build/mxlt-utils.app` and `build/mxlt-utils Fixture.app`. Set `FIXTURE_BUNDLE_PATH` for a different fixture location.

For Auto-eject installers, test the bundled app. It includes the [Apple Events entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events) and [usage description](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription) for Finder access. The standalone SwiftPM executable lacks the app's signed identity and permission message.

For SDKs 26 and later the app build passes the selected SDK version and the macOS 14 deployment target separately to the linker. Check both with `xcrun vtool -show-build "$APP_BUNDLE_PATH/Contents/MacOS/MxltUtils"`. Reporting the deployment target as the SDK can put native controls in compatibility mode.

The builders require a physical existing parent outside protected directories and reject symlinks, nested bundles and ambiguous destinations. Only a previously generated development app with the matching identifier, executable, valid ad hoc signature, directory identity and adjacent hidden development marker can be rebuilt in place. Keep the marker with that output. Use a fresh path for legacy, moved, unrecognized or distribution bundles. Never remove an existing artifact to satisfy a guard.

The scripts assemble and verify a private sibling, recheck the original destination, then publish without clobbering a new destination. Repeat development builds swap the generated contents while retaining the outer directory and roll back failed verification. Distribution builds always require a new path.

The script places caches in `.build/` and disables SwiftPM's build sandbox for the local bundle route; it does not disable macOS application protections. Xcode/SwiftPM output, test evidence, fixtures, and release artifacts remain ignored. Never commit credentials or signing material.

Regenerate the app icon representations from `Resources/AppIcon-source.png` with `./scripts/generate-icon.sh`. The generator uses explicit bitmap dimensions for every standard and Retina size, preserving the artwork and transparency. The committed `.icns` and PNG make normal builds independent of icon generation. The menu bar uses a template image of the cursor and close cross and switches to a pause symbol when paused.

## Workflow

Keep main buildable. Use focused, signed commits with the existing developer identity. Short feature branches are useful for longer changes; fast-forward integration preserves meaningful commits. A PR is appropriate when review is helpful, but not required for every small change. Do not force-push main or move published tags.

Before committing: inspect the diff and staged files, run relevant tests and the app bundle build for source changes, and run `git diff --check` plus `git diff --cached --check`. Full established checks precede a release. Documentation-only changes need content/link/whitespace checks.

CI uses GitHub's `macos-15` image and explicitly selects Xcode 16.4 (Swift 6.1). The [runner inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md) documents its availability. CI checks the submitted PR or push range, including an initial push against the empty tree. It runs Debug and Release tests, opt-in concurrency diagnostics, runner and script checks, disposable build-guard tests, fixture dispatch and ad hoc bundle verification. It checks the host architecture, minimum OS, plists and signatures. It needs only read access to contents. Signing and notarization credentials stay outside CI.
