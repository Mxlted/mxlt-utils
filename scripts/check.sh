#!/bin/bash
# Runs the routine checks in parallel and prints one line for each.
#
#   ./scripts/check.sh               every check
#   ./scripts/check.sh debug scripts only the named checks
#
# Nothing here launches the app, posts input, needs signing credentials or
# touches installed software. Full logs stay in .build/check/.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
root="$(pwd -P)"
logs="$root/.build/check"
all=(debug release scripts guards bundles docs)

check_debug() { swift test; }

# Every compile gets its own build folder. Sharing one would serialize the checks.
check_release() { swift test -c release --scratch-path .build/release-tests; }

check_scripts() {
  for script in scripts/*.sh; do bash -n "$script"; done
  node --check scripts/read-browser-evidence.mjs
  ./scripts/run-fixture-pair.py --help > /dev/null
  for tool in scripts/run-{native,browser}-checks.swift scripts/measure-input-cost.swift; do
    xcrun swiftc -swift-version 5 -typecheck "$tool"
  done
}

check_guards() {
  # Tests that use real settings files can stop macOS from saving any app's settings.
  if grep -rn 'UserDefaults(suiteName' Tests; then echo "FAIL: use MemoryDefaults in tests"; return 1; fi
  ./scripts/test-build-guards.sh
}

check_bundles() {
  mkdir -p build
  scratch="$(mktemp -d "$root/build/check.XXXXXX")"
  export FIXTURE_BUNDLE_PATH="$scratch/mxlt-utils Fixture.app" APP_BUNDLE_PATH="$scratch/mxlt-utils.app"
  ./scripts/build-fixture.sh
  CODE_SIGN_IDENTITY=- ./scripts/build.sh
  for bundle in "$FIXTURE_BUNDLE_PATH" "$APP_BUNDLE_PATH"; do
    plist="$bundle/Contents/Info.plist"
    codesign --verify --deep --strict "$bundle"
    plutil -lint "$plist"
    test "$(plutil -extract LSMinimumSystemVersion raw "$plist")" = 14.0
    binary="$bundle/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
    lipo "$binary" -verify_arch "$(uname -m)"
    xcrun vtool -show-build "$binary" | grep -E 'minos 14\.0$'
  done
  "$FIXTURE_BUNDLE_PATH/Contents/MacOS/MxltUtilsFixture" --check-tab-dispatch
  rm -rf "$scratch" # Kept for inspection when anything above fails.
}

check_docs() {
  /usr/bin/python3 scripts/check-links.py
  # Committed, staged and unstaged changes since the published branch.
  base=HEAD
  if git rev-parse --verify --quiet origin/main > /dev/null; then base="$(git merge-base origin/main HEAD)"; fi
  git diff --check "$base" --
}

# Each check runs in a fresh shell. Calling the function from the `if` below
# would switch off errexit inside it and hide every failure but the last.
if [[ "${1:-}" == --one ]]; then
  "check_$2"
  exit
fi

for name in "$@"; do
  [[ " ${all[*]} " == *" $name "* ]] || { echo "Unknown check: $name. Choose from: ${all[*]}" >&2; exit 2; }
done
(( $# )) || set -- "${all[@]}"

run() {
  local log="$logs/$1.log" start=$SECONDS detail warnings
  if bash "$root/scripts/check.sh" --one "$1" > "$log" 2>&1; then
    # XCTest prints one total per test bundle.
    detail="$(awk '/^Test Suite .All tests. passed/ { getline; n += $2 } END { if (n) print n " tests" }' "$log")"
    warnings="$(grep -cE '^/.*: warning:' "$log" || true)"
    if (( warnings )); then detail="${detail:+$detail, }$warnings warnings in $log"; fi
    printf 'ok      %-8s %3ss  %s\n' "$1" $((SECONDS - start)) "$detail"
  else
    printf 'FAILED  %-8s %3ss  %s\n' "$1" $((SECONDS - start)) "$log"
    { grep -E 'error:|FAIL|failed' "$log" || tail -15 "$log"; } | cut -c1-300 | head -15 | sed 's/^/          /'
    return 1
  fi
}

mkdir -p "$logs"
pids=()
for name in "$@"; do run "$name" & pids+=("$!"); done
status=0
for pid in "${pids[@]}"; do wait "$pid" || status=1; done
exit "$status"
