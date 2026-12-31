#!/usr/bin/env python3
"""rom-updates.py — has Ausdauersportler changed his ROMs since our latest release?

  tools/rom-updates.py <full IMAC-EFI-BOOT-SCREEN clone> <owner/repo> [--dry-run]

Compares the ROMs in the clone's HEAD with those in the latest published release and
keeps one GitHub issue about the difference: opened when files change, updated (with a
comment) when they change again, closed once a release includes them. An issue you
close yourself stays closed until his files change again. It never builds or
publishes anything. Needs `gh` with permission to write issues.
Run daily by .github/workflows/rom-updates.yml.

SPDX-License-Identifier: MIT
"""
import hashlib
import importlib.util
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("check_roms", os.path.join(HERE, "check-roms.py"))
check = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check)
CATALOG = os.path.join(HERE, "..", "catalog", "imac-boot-screen-matrix.json")
UPSTREAM = "https://github.com/Ausdauersportler/IMAC-EFI-BOOT-SCREEN"
TITLE = "Ausdauersportler's BIOS files have changed"
BOT = "github-actions[bot]"
MARK = re.compile(r"<!-- rom-updates:([0-9a-f]{64}) -->")


def run(*a, **kw):
    return subprocess.run(a, check=True, stdout=subprocess.PIPE, encoding="utf-8", **kw).stdout


def gh(path, method="GET", body=None):
    args = ["gh", "api", "-X", method, path]
    return json.loads(run(*args, "--input", "-", input=json.dumps(body)) if body else run(*args))


def released_commit(clone, release):
    """The upstream commit a release was built from."""
    m = re.search(r"IMAC-EFI-BOOT-SCREEN.*commit `([0-9a-f]{40})`", release.get("body") or "")
    if m and subprocess.run(["git", "-C", clone, "cat-file", "-e", m[1] + "^{commit}"], stderr=subprocess.DEVNULL).returncode == 0:
        return m[1]
    # up to 0.5.0 the notes didn't say: take what he had published by then
    rev = run("git", "-C", clone, "rev-list", "-1", "--before=" + release["published_at"], "HEAD").strip()
    if not rev:
        sys.exit("✗ can't tell which upstream commit the latest release was built from")
    return rev


def code(s):            # upstream file names go into the issue as inert code
    return "`" + re.sub(r"[`\r\n]", "?", s) + "`"


def section(title, names):
    names = list(names)
    return [f"**{title}**", *(f"- {n}" for n in names), ""] if names else []


def main(argv):
    dry = "--dry-run" in argv
    argv = [a for a in argv if a != "--dry-run"]
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 64
    clone, repo = argv[1:]
    release = gh(f"repos/{repo}/releases/latest")
    base, head = released_commit(clone, release), run("git", "-C", clone, "rev-parse", "HEAD").strip()
    old, new = check.upstream(clone, base), check.upstream(clone, head)
    with open(CATALOG, encoding="utf-8") as f:
        listed = {r["file"] for c in json.load(f)["cards"] for r in c["roms"]}

    added = sorted(set(new) - set(old))
    removed = sorted(set(old) - set(new))
    changed = sorted(n for n in set(old) & set(new) if old[n] != new[n])
    # ROMs in a folder the build doesn't know would be left out without a word
    files = run("git", "-C", clone, "ls-tree", "-r", "-z", "--name-only", head).split("\0")
    unknown = sorted(p for p in files if p.lower().endswith((".rom", ".rom.zip"))
                     and not p.rsplit("/", 1)[-1].startswith("._") and p.split("/")[0] not in check.FOLDERS)
    missing = sorted(listed - set(new))
    differs = bool(added or removed or changed or unknown or missing)

    state = json.dumps([sorted((n, sorted(h)) for n, h in new.items()), unknown, missing])
    mark = hashlib.sha256(state.encode()).hexdigest()
    tag = release["tag_name"]
    body = "\n".join([
        f"[His library]({UPSTREAM}) differs from the files in **{tag}**: "
        f"{len(added)} added, {len(changed)} changed, {len(removed)} removed. [See his commits]({UPSTREAM}/compare/{base}...{head})", "",
        "The next release build picks these files up by itself, unmodified. Nothing has been built or published.", "",
        *section("⚠️ The release build will stop: the card list recommends files he no longer has", map(code, missing)),
        *section("⚠️ In folders the build doesn't know, so they'd be left out (`tools/fetch-roms.sh`, `tools/check-roms.py`)", map(code, unknown)),
        *section("Added", (code(n) + ("" if n in listed else " (not in the card list, so Graphics Card won't recommend it yet)") for n in added)),
        *section("Changed", map(code, changed)),
        *section("Removed", map(code, removed)),
        "Close this issue to skip these changes. You'll hear again if his files change again.", "",
        f"<!-- rom-updates:{mark} -->"])

    print(body if differs else f"✓ {tag} has all of his current ROMs ({len(new)})")
    if dry:
        return 0

    ours = [i for i in gh(f"repos/{repo}/issues?state=all&creator={BOT.replace('[', '%5B').replace(']', '%5D')}&per_page=100")
            if "pull_request" not in i and i["user"]["login"] == BOT and MARK.search(i.get("body") or "")]
    current = next((i for i in ours if i["state"] == "open"), None)
    if not differs:
        if current:
            gh(f"repos/{repo}/issues/{current['number']}/comments", "POST", {"body": f"{tag} includes all of his current files."})
            gh(f"repos/{repo}/issues/{current['number']}", "PATCH", {"state": "closed"})
    elif current:
        if MARK.search(current["body"])[1] != mark:
            gh(f"repos/{repo}/issues/{current['number']}", "PATCH", {"body": body})
            gh(f"repos/{repo}/issues/{current['number']}/comments", "POST", {"body": "His files changed again. The list above is up to date."})
        elif current["body"].replace("\r\n", "\n") != body:
            gh(f"repos/{repo}/issues/{current['number']}", "PATCH", {"body": body})
    elif ours and MARK.search(ours[0]["body"])[1] == mark:      # newest first
        print(f"already reported in issue {ours[0]['number']}, which was closed")
    else:
        gh(f"repos/{repo}/issues", "POST", {"title": TITLE, "body": body})
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
