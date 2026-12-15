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
plutil -replace CFBundleIdentifier -string com.example.unrelated "$app/Contents/Info.plist"
touch "$app/Contents/sentinel"
deny "$app" "$app"
for mode in 077 022; do
  (umask "$mode"; mkdir "$work/stage-$mode"; chmod 755 "$work/stage-$mode"
   "$root/scripts/bundle-guard.py" modes "$work/stage-$mode" "$app" MxltUtils
   test "$(stat -f %Lp "$work/stage-$mode")" = 755)
done
echo "Build guards passed"
