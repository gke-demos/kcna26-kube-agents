"""Summarise kube-agents release notes for an upgrade: the entries an install can see.

Fetches each release's notes with `gh`, drops CI, eval, bench, test and
maintainer-doc entries, shortens the author/URL tail to (#PR), and prints
"<version> <entry>" lines, then the entries marked breaking. Also prints the
upgrade page's breaking-change rows for those releases, from the newest release
given, which is where kube-agents lists what an upgrade has to act on. The newest
release's own rows are not in the table at its tag: they are fragments under
docs/upgrade-pending/ until the next release's relabel moves them, so those are
read at that tag and printed as `pending` rows.

Usage: python3 -I tools/release_notes.py VERSION...   (e.g. 0.32.0 0.33.0)
"""

import json
import re
import subprocess
import sys

REPO = "gke-labs/kube-agents"
UPGRADE_PAGE = "docs/site/src/content/docs/install/upgrade.md"
PENDING_DIR = "docs/upgrade-pending"
PENDING_SUFFIX = ".yaml"
PENDING_ROW = "| pending "  # how the table held them before the fragments
# A fragment holds two keys, each a quoted YAML scalar that Prettier may wrap.
FRAGMENT_KEY = re.compile(r"^(change|meets):\s*(.*?)(?=^\w+:|\Z)", re.M | re.S)
TAIL = re.compile(r" by @[\w-]+(?: \[bot\])? in https://github\.com/gke-labs/kube-agents/pull/(\d+)$")
NOISE = re.compile(
    r"^(ci|test|style|chore\((?:ci|eval)|docs\((?:designs?|rules|skills|ci|eval|bench|ownership|success-criteria|testing-strategy|ci-pool)"
    r"|feat\((?:bench|eval|ci|ci-health|eval-dashboard|replay-proxy)|fix\((?:bench|eval|ci|ci-health|replay-proxy|ci-eval|eval-dashboard)"
    r"|refactor\((?:bench|ci)|perf\(bench)[(:!,]",
    re.I,
)
BREAKING = re.compile(r"^\w+(\([^)]*\))?!:|BREAKING")
ROW_WIDTH = 900


def gh(*args):
    return subprocess.run(["gh", *args], capture_output=True, text=True, check=True).stdout


def raw(path, ref):
    return gh("api", "-H", "Accept: application/vnd.github.raw", f"repos/{REPO}/contents/{path}?ref={ref}")


def unquote(value):
    value = " ".join(value.split())
    if len(value) > 1 and value[0] == value[-1] == '"':
        return value[1:-1].replace('\\"', '"')
    if len(value) > 1 and value[0] == value[-1] == "'":
        return value[1:-1].replace("''", "'")
    return value


def pending_rows(ref):
    try:
        names = json.loads(gh("api", f"repos/{REPO}/contents/{PENDING_DIR}?ref={ref}", "--jq", "[.[].name]"))
    except subprocess.CalledProcessError:
        return  # no fragments at this tag: its rows are the table's PENDING_ROW lines
    for name in sorted(n for n in names if n.endswith(PENDING_SUFFIX)):
        keys = {k: unquote(v) for k, v in FRAGMENT_KEY.findall(raw(f"{PENDING_DIR}/{name}", ref))}
        yield f"| pending | {keys.get('change', name)} | {keys.get('meets', '')} |"


def notes(version):
    body = json.loads(gh("release", "view", version, "-R", REPO, "--json", "body"))["body"]
    for line in body.splitlines():
        if line.startswith("* "):
            yield TAIL.sub(r" (#\1)", line[2:])


def main(versions):
    total = kept = 0
    breaking = []
    for v in versions:
        for entry in notes(v):
            total += 1
            if NOISE.match(entry):
                continue
            kept += 1
            print(f"{v} {entry}")
            if BREAKING.search(entry):
                breaking.append(f"{v} {entry}")
    print(f"\n{kept} of {total} entries kept; {len(breaking)} marked breaking")
    for b in breaking:
        print("  " + b)
    page = raw(UPGRADE_PAGE, versions[-1])
    rows = [r for r in page.splitlines() if any(r.startswith(f"| {v} ") for v in versions)]
    print(f"\nupgrade-page rows for {', '.join(versions)}: {len(rows)}")
    for r in rows:
        print("  " + r[:ROW_WIDTH])
    pending = [r for r in page.splitlines() if r.startswith(PENDING_ROW)] + list(pending_rows(versions[-1]))
    print(f"\n{versions[-1]}'s own rows (labelled pending at its tag): {len(pending)}")
    for r in pending:
        print("  " + r[:ROW_WIDTH])


if __name__ == "__main__":
    main(sys.argv[1:])
