#!/usr/bin/python3
"""Build-time checks and atomic, same-volume publication for macOS bundles."""
import ctypes
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys


def require(condition, message):
    if not condition:
        raise SystemExit("Refusing build: " + message)


def identity(path):
    info = path.lstat()
    return f"{info.st_dev}-{info.st_ino}"


def checked_path(raw):
    path = Path(raw).absolute()
    require(path.suffix == ".app" and path.stem.strip() and ".." not in path.parts,
            "use an unambiguous .app path")
    require(path.parent.is_dir() and path.resolve() == path and not path.is_symlink(),
            "use an existing physical parent and no symlinks")
    for parent in path.parents:
        require(parent.name.lower() not in ("applications", "system", "volumes", "library")
                and parent.suffix.lower() != ".app", "protected location")
    return path


def verify(path):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", path], check=True)


def development_hash(path, executable, identifier):
    require(path.is_dir() and set(path.iterdir()) == {path / "Contents"}, "unexpected bundle layout")
    require(not any(item.is_symlink() for item in path.rglob("*")), "symlink inside bundle")
    with (path / "Contents/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    require(info.get("CFBundleExecutable") == executable and info.get("CFBundleIdentifier") == identifier,
            "unrelated bundle")
    verify(path)
    details = subprocess.check_output(["codesign", "-dvvv", path], stderr=subprocess.STDOUT, text=True)
    hashes = re.findall(r"^CDHash=([0-9a-f]{40})$", details, re.M)
    signatures = re.findall(r"^Signature=.*$", details, re.M)
    require(signatures == ["Signature=adhoc"] and "Authority=" not in details and len(hashes) == 1,
            "signature is not unambiguously ad hoc")
    return hashes[0]


def marker(path):
    return path.with_name("." + path.name + ".mxlt-development")


def inspect(path, executable, identifier, signing):
    record = marker(path)
    parent = identity(path.parent)
    require(not record.is_symlink(), "invalid development marker")
    if not path.exists():
        require(not record.exists(), "orphaned marker, choose a fresh path")
        return parent + ":new"
    require(signing == "-" and record.is_file(), "only generated development apps can be replaced")
    digest = development_hash(path, executable, identifier)
    require(record.read_text() == identity(path) + ":" + digest, "development marker mismatch")
    return ":".join((parent, identity(path), identity(path / "Contents"), digest, identity(record)))


def rename(source, destination, swap=False):
    # Darwin renamex_np with RENAME_SWAP or RENAME_EXCL. No remove-then-move gap.
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renamex_np(os.fsencode(source), os.fsencode(destination), 2 if swap else 4):
        raise OSError(ctypes.get_errno(), "atomic bundle publication failed")


def publish(raw, executable, identifier, signing, expected, staged):
    stage = Path(staged)
    path = checked_path(raw)
    fresh = expected.endswith(":new")
    if signing == "-":
        digest = development_hash(stage, executable, identifier)
        receipt = stage.parent / "receipt"
        receipt.write_text(identity(stage if fresh else path) + ":" + digest)
    else:
        verify(stage)
    require(inspect(path, executable, identifier, signing) == expected, "destination changed during build")
    source, destination = (stage, path) if fresh else (stage / "Contents", path / "Contents")
    rename(source, destination, swap=not fresh)
    try:
        verify(path)
        if signing == "-":
            rename(receipt, marker(path), swap=not fresh)
    except BaseException:
        rename(destination, source, swap=not fresh)
        raise


def modes(root, app, executable):
    if root != "-":
        require(stat.S_IMODE(Path(root).stat().st_mode) == 0o755, "volume root must be 0755")
    app = Path(app)
    binary = app / "Contents/MacOS" / executable
    require(binary.is_file(), "missing executable")
    for item in (app, *app.rglob("*")):
        required = 0o755 if item.is_dir() or item == binary else 0o644
        require(not item.is_symlink() and item.stat().st_mode & required == required,
                "inaccessible resource " + str(item))


if __name__ == "__main__":
    command, *args = sys.argv[1:]
    if command == "inspect":
        print(inspect(checked_path(args[0]), *args[1:]))
    elif command == "publish":
        publish(*args)
    elif command == "modes":
        modes(*args)
    else:
        raise SystemExit("Unknown guard command")
