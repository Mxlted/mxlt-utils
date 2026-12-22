#!/usr/bin/python3
"""Check that relative links in the tracked Markdown files reach a real file and heading."""
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
fence = re.compile(r"^(```|~~~).*?^\1", re.M | re.S)
link = re.compile(r"\]\(<?([^)>\s]+)>?\)|(?:src|srcset|href)=\"([^\"]+)\"")


def anchors(path):
    """GitHub's heading anchors: lowercase, punctuation dropped, spaces to hyphens."""
    found = set()
    for title in re.findall(r"^#{1,6} (.+)$", fence.sub("", path.read_text()), re.M):
        title = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", title).strip().lower()
        slug, count = re.sub(r"[^\w\- ]", "", title).replace(" ", "-"), 0
        while (name := slug if not count else f"{slug}-{count}") in found:
            count += 1
        found.add(name)
    return found


listed = subprocess.run(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "*.md"],
                        cwd=root, check=True, capture_output=True, text=True).stdout
pages = [root / name for name in listed.split("\0") if name and (root / name).exists()]
# Local agent notes are untracked, but a stale link there wastes the next session.
pages += [path for path in (root / "AGENTS.md", root / ".agent/STATE.md") if path.exists() and path not in pages]
problems, checked = [], 0
for page in pages:
    for match in link.finditer(fence.sub("", page.read_text())):
        target = match.group(1) or match.group(2)
        if re.match(r"[a-z][a-z0-9+.-]*:", target):
            continue
        checked += 1
        name, _, anchor = target.partition("#")
        path = (page.parent / name).resolve() if name else page
        if not path.exists():
            problems.append(f"{page.relative_to(root)}: missing file {target}")
        elif anchor and path.suffix == ".md" and anchor not in anchors(path):
            problems.append(f"{page.relative_to(root)}: missing heading {target}")
print("\n".join(f"error: {problem}" for problem in problems) or f"{checked} links in {len(pages)} pages")
sys.exit(bool(problems))
