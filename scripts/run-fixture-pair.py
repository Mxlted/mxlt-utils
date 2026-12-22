#!/usr/bin/python3
"""Exercise a negative native case and its required fresh positive control."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
FIXTURE_ID = "com.mxlted.mxlt-utils.fixture"
PAIRS = {
    "cancel-close": ("quit", ["--dirty"]),
    "cancel-close-escape": ("quit", ["--dirty"]),
    "replacement": ("quit", ["--replace"]),
    "remaining-window": ("quit", ["--windows=2"]),
    "minimized-window": ("quit", ["--windows=2", "--minimize-first"]),
    "tab-remains": ("tab-last", ["--tabs=2"]),
    "command-remains": ("command-last", ["--tabs=2"]),
    "middle-tab-remains": ("middle-tab-last", ["--tabs=2"]),
    "middle-tab-window": ("middle-tab-last", ["--windows=2"]),
    "shift-bypass": ("middle-tab-last", []),
    "stale-replay": ("click", []),
    "covered-target": ("click", ["--windows=2"]),
    "moved-target": ("click", []),
    "rapid-cancel": ("click", []),
}


def run_case(app, directory, case, flags, disabled):
    state = directory / (case + "-state.json")
    with (directory / (case + ".log")).open("x") as log:
        child = subprocess.Popen([app / "Contents/MacOS/MxltUtilsFixture", "--state-path", state, *flags],
                                 stdout=log, stderr=log)
        try:
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline and child.poll() is None:
                if state.exists():
                    evidence = json.loads(state.read_text())
                    if evidence["pid"] != child.pid or evidence["bundleID"] != FIXTURE_ID:
                        raise SystemExit("Fixture identity changed")
                    if "--minimize-first" not in flags or evidence["windows"][0]["minimized"]:
                        break
                time.sleep(0.05)
            else:
                raise SystemExit("Fixture failed to become ready")
            args = ["/usr/bin/swift", ROOT / "scripts/run-native-checks.swift",
                    "--state-path", state, "--case", case]
            if disabled:
                args.append("--scroll-disabled")
            with (directory / (case + ".json")).open("x") as result:
                subprocess.run(args, stdout=result, check=True)
        finally:
            # Only an unreaped direct child started here can be terminated.
            if child.poll() is None:
                child.terminate()
            child.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--case", choices=sorted(PAIRS), required=True)
    parser.add_argument("--fixture", type=Path, default=ROOT / "build/mxlt-utils Fixture.app")
    parser.add_argument("--scroll-disabled", action="store_true")
    args = parser.parse_args()
    control, flags = PAIRS[args.case]
    if args.scroll_disabled and control == "click":
        parser.error("Replay cases need scrolling enabled")
    app = args.fixture.resolve(strict=True)
    if ROOT / "build" not in app.parents or app.suffix != ".app":
        parser.error("Use a disposable fixture under build/")
    with (app / "Contents/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if info.get("CFBundleIdentifier") != FIXTURE_ID or info.get("CFBundleExecutable") != "MxltUtilsFixture":
        parser.error("Unexpected fixture identity")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
    directory = Path(tempfile.mkdtemp(prefix="native-pair.", dir=ROOT / "build"))
    print("Results in", directory, flush=True)
    negative = "remaining-window" if args.case == "minimized-window" else args.case
    run_case(app, directory, negative, flags, args.scroll_disabled)
    run_case(app, directory, control, [], args.scroll_disabled)
    print("Passed", args.case, "and", control)


if __name__ == "__main__":
    main()
