# Releasing

Normal CI stays independent of signing credentials. Release locally with an installed Developer ID Application identity and an existing `notarytool` Keychain profile. Never export keys or upload credentials to Actions.

Release pages use one title: `VERSION - Short description`, with a plain hyphen and no em dashes. Keep the opening `#` title in the standalone Markdown notes, but omit that line and its following blank line from the GitHub release body. GitHub displays the release title itself.

Start with a short summary of the user-visible change. Use concise `Changes`, `Added`, or `Fixed` sections when they help, and describe the affected behavior directly. Keep small fixes short. Include version-specific DMG and checksum links, system requirements, installation steps, and a source or comparison link. Avoid slogans, repeated feature pitches, and internal implementation detail that does not help the reader. Keep test counts, release verification logs, and preview coverage reports in [Test results](TEST-RESULTS.md) and local release records, rather than a validation or preview-limits section in the release notes. Mention any required upgrade action or relevant behavior restriction alongside the affected change.

1. Finish the relevant [live checks](TESTING.md#live-checks) and run `./scripts/check.sh` on the final commit. Review input safety and ensure no reference repository, agent notes, secrets, or generated output is indexed. Confirm source provenance and license notices.
2. Update `Resources/Info.plist`, changelog, release notes, and verification evidence. Leave the README's download links on the published version, because the new files don't exist yet. Before you commit, check that the `notarytool` profile still works. It can't be read while the Mac is locked: `xcrun notarytool history --keychain-profile "$NOTARY_PROFILE"`. Commit and push, then require CI success on that exact source commit. Use a semantic `v0.x.y` tag; never move a published tag.
3. Build once from the final clean commit into a fresh artifact directory. Keep that commit and all subsequent submission IDs in local release records. The build guard requires a new path for distribution. Use a physical parent with no symlink aliases. Keep each submission and all outputs in that release’s own directory.

```sh
export CODE_SIGN_IDENTITY='Developer ID Application: YOUR NAME (TEAMID)'
export NOTARY_PROFILE='YOUR_EXISTING_KEYCHAIN_PROFILE'
mkdir -p build
release="$(mktemp -d "$PWD/build/release.XXXXXX")"
export APP_BUNDLE_PATH="$release/mxlt-utils.app"
./scripts/build.sh
codesign --verify --deep --strict "$APP_BUNDLE_PATH"
codesign -dv --verbose=4 "$APP_BUNDLE_PATH"
lipo -archs "$APP_BUNDLE_PATH/Contents/MacOS/MxltUtils"
```

4. Create a private ZIP solely for app notarization. Submit, wait for **Accepted**, inspect the notary log, then staple and validate the app. Resume an existing submission after a timeout instead of submitting another copy.

```sh
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE_PATH" "$release/app-notary-input.zip"
xcrun notarytool submit "$release/app-notary-input.zip" --keychain-profile "$NOTARY_PROFILE" --output-format json
# Save the returned ID, then:
xcrun notarytool wait APP_SUBMISSION_ID --keychain-profile "$NOTARY_PROFILE" --output-format json
xcrun notarytool log APP_SUBMISSION_ID --keychain-profile "$NOTARY_PROFILE" "$release/app-notary-log.json"
xcrun stapler staple "$APP_BUNDLE_PATH"
xcrun stapler validate "$APP_BUNDLE_PATH"
```

5. Package the already finalized app with an Applications shortcut. The packaging script validates the source, rejects overwrites and output inside the app, and never rebuilds or modifies it. The filename includes the binary's actual architecture slices. The packager keeps its workspace private, sets the public volume root to 0755, verifies traversal, executable and resource permissions and mounts the new image read-only with ownership enabled. It refuses an existing output even if another process creates it during packaging.

```sh
version="$(plutil -extract CFBundleShortVersionString raw "$APP_BUNDLE_PATH/Contents/Info.plist")"
archs="$(lipo -archs "$APP_BUNDLE_PATH/Contents/MacOS/MxltUtils" | tr ' ' '-')"
export DMG_OUTPUT_PATH="$release/mxlt-utils-$version-macos-$archs.dmg"
./scripts/package-dmg.sh
xcrun notarytool submit "$DMG_OUTPUT_PATH" --keychain-profile "$NOTARY_PROFILE" --output-format json
xcrun notarytool wait DMG_SUBMISSION_ID --keychain-profile "$NOTARY_PROFILE" --output-format json
xcrun notarytool log DMG_SUBMISSION_ID --keychain-profile "$NOTARY_PROFILE" "$release/dmg-notary-log.json"
xcrun stapler staple "$DMG_OUTPUT_PATH"
xcrun stapler validate "$DMG_OUTPUT_PATH"
codesign --verify --strict "$DMG_OUTPUT_PATH"
hdiutil verify "$DMG_OUTPUT_PATH"
(cd "$release" && set -C && shasum -a 256 "$(basename "$DMG_OUTPUT_PATH")" > SHA256SUMS.txt)
```

6. Mount the stapled DMG with `hdiutil attach -readonly -owners on -nobrowse`. Check `Applications` points to `/Applications` and run `./scripts/bundle-guard.py modes "$mount" "$mount/mxlt-utils.app" MxltUtils` using the actual mount path. Verify another account can traverse the volume and read the app. Copy its app into a fresh directory and verify strict signature, stapled ticket, executable permissions, architecture, and version. Use `syspolicy_check distribution` if available. A Gatekeeper assessment with a security-disabled override is not proof of default enforcement. Do not change system security settings. Run the packaged app for a final smoke check, without duplicate feature monitors.
7. Tag the validated source, create a draft release, and upload only the final stapled DMG plus `SHA256SUMS.txt`. Verify GitHub asset digests and independently download and compare bytes. Publish a prerelease only when the core quit/scroll interactions, click preservation, and cleanup have passed available running-app checks. Broader physical/OS coverage can remain explicitly documented. Once the release is public, point the README's download links at it in a separate commit.
8. If those basic live checks, signing credentials, or required manual actions remain blocked, preserve all completed artifacts and prepare a **draft** with the exact remaining blocker. Never substitute an unsigned public release. Verify the release URL/status/assets afterward and retain local submission/artifact records.

A release title, tag, bundle version, build number, source commit, and checksum must agree. Do not rebuild or edit the app after signing/stapling, or recalculate checksums before the final stapling changes. Future updates initially use the GitHub Releases link; no automatic updater is included.

The bundle must declare `CFBundleSupportedPlatforms` as an array containing `MacOSX`. Without this marker, macOS can classify an arm64-only bundle as iOS even when its executable targets macOS. Check the installed candidate's platform in System Information (or `system_profiler SPApplicationsDataType -json`); signature and notarization checks alone do not catch this metadata error.
