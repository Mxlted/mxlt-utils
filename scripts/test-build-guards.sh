#!/bin/bash
# Disposable packaging tests. Never inspect an installed app or use a signing identity.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
work="$(mktemp -d "$root/build-guard.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin" "$work/out" "$work/Applications"
export TEST_ROOT="$work" PATH="$work/bin:$PATH" CODE_SIGN_IDENTITY=-
cat > "$work/bin/swift" <<'STUB'
#!/bin/bash
set -eu
if [[ "$*" == *--show-bin-path* ]]; then
  echo "$TEST_ROOT/bin"
  if [[ -n "${RACE:-}" ]]; then
    mkdir -p "$RACE/Contents"
    touch "$RACE/Contents/sentinel"
  fi
fi
STUB
cat > "$work/bin/codesign" <<'STUB'
#!/bin/bash
set -eu
case "$1" in
  -d*) case "${SIGNATURE:-adhoc}" in
    adhoc) printf 'Signature=adhoc\nCDHash=1234567890abcdef1234567890abcdef12345678\n' >&2 ;;
    signed) echo "Authority=Developer ID Application: Test" >&2 ;;
    unknown) echo 'no fields' >&2 ;;
    error) exit 2 ;;
  esac ;;
  --force) [[ -z "${FAIL_SIGN:-}" ]] ;;
esac
STUB
printf 'original' > "$work/bin/MxltUtils"
chmod 755 "$work/bin/"*
build() { APP_BUNDLE_PATH="$1" "$root/scripts/build.sh" > "$work/log" 2>&1; }
deny() {
  if build "$1"; then echo "Unexpected replacement: $1" >&2; exit 1; fi
  if [[ -n "${2:-}" ]]; then test -f "$2/Contents/sentinel"; fi
}
app="$work/out/test.app"
mkdir -p "$app/Contents/_CodeSignature"
touch "$app/Contents/sentinel"
SIGNATURE=unknown deny "$app" "$app"
app="$work/out/generated.app"
(umask 077; build "$app")
test "$(stat -f %Lp "$app")" = 755
test "$(stat -f %Lp "$app/Contents/Resources/LICENSE")" = 644
inode="$(stat -f %i "$app")"
printf 'replacement' > "$work/bin/MxltUtils"
FAIL_SIGN=1 deny "$app"
test "$(cat "$app/Contents/MacOS/MxltUtils")" = original
for signature in signed error unknown; do SIGNATURE="$signature" deny "$app"; done
CODE_SIGN_IDENTITY='Developer ID Application: Test' deny "$app"
test "$(cat "$app/Contents/MacOS/MxltUtils")" = original
(umask 022; build "$app")
test "$(stat -f %i "$app")" = "$inode"
cmp "$work/bin/MxltUtils" "$app/Contents/MacOS/MxltUtils"
ln -s "$app" "$work/link.app"
ln -s "$work/out" "$work/alias"
deny "$work/link.app"
deny "$work/alias/new.app"
deny "$work/Applications/test.app"
deny "$app/Contents/new.app"
deny "$work/out/no-extension"
RACE="$work/out/race.app" deny "$work/out/race.app" "$work/out/race.app"
# Run the packager itself under both umasks. Mock only the signing, stapling
# and disk services. Verify the real ditto copy and no-clobber output path.
cat > "$work/bin/xcrun" <<'STUB'
#!/bin/bash
[[ "$1 $2" = 'stapler validate' ]]
STUB
cat > "$work/bin/lipo" <<'STUB'
#!/bin/bash
uname -m
STUB
cat > "$work/bin/hdiutil" <<'STUB'
#!/bin/bash
set -euo pipefail
case "$1" in
  create)
    while [[ "$1" != -srcfolder ]]; do shift; done
    test "$(stat -f %Lp "$2")" = 755
    test "$(stat -f %Lp "$(dirname "$2")")" = 700
    test "$(readlink "$2/Applications")" = /Applications
    printf 'image' > "$3" ;;
  attach)
    test "$2 $3 $4 $5 $6" = "-readonly -owners on -nobrowse -mountpoint"
    ditto "$(dirname "$8")/contents" "$7"
    chmod 755 "$7"
    if [[ -n "${BAD_MOUNT:-}" ]]; then chmod 700 "$7"; fi ;;
  detach) test -d "$2" ;;
  verify)
    if [[ -n "${DMG_RACE:-}" ]]; then printf 'untouched' > "$DMG_OUTPUT_PATH"; fi ;;
  *) exit 1 ;;
esac
STUB
chmod 755 "$work/bin/"*
package() {
  APP_BUNDLE_PATH="$app" CODE_SIGN_IDENTITY='Developer ID Application: Test' DMG_OUTPUT_PATH="$1" \
    "$root/scripts/package-dmg.sh" > "$work/package.log" 2>&1
}
for mode in 077 022; do
  image="$work/out/$mode.dmg"
  (umask "$mode"; package "$image") || { cat "$work/package.log"; exit 1; }
  test "$(cat "$image")" = image
  if package "$image"; then exit 1; fi
done
if BAD_MOUNT=1 package "$work/out/bad.dmg"; then exit 1; fi
test ! -e "$work/out/bad.dmg"
if DMG_RACE=1 package "$work/out/race.dmg"; then exit 1; fi
test "$(cat "$work/out/race.dmg")" = untouched
if FIXTURE_BUNDLE_PATH="$app" "$root/scripts/build-fixture.sh" > "$work/log" 2>&1; then exit 1; fi
cmp "$work/bin/MxltUtils" "$app/Contents/MacOS/MxltUtils"
plutil -replace CFBundleIdentifier -string com.example.unrelated "$app/Contents/Info.plist"
touch "$app/Contents/sentinel"
deny "$app" "$app"
echo "Build guards passed"
