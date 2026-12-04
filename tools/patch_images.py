#!/usr/bin/env python3
"""Point a fleet repo's Online Boutique services at the patched images.

Usage: patch_images.py <fleet-repo-dir> [<pins-file>]

Run after vendor_apps.py and plant_defects.py. For every service in the pins
file (tools/patched_images.txt, written by scripts/boutique-images.sh), sets
the image of clusters/*/namespaces/online-boutique/<service>.yaml to the
patched image, pinned by digest. It works on any cluster directory, so the
same step serves the prod and the staging fleet repo, and running it twice
changes nothing.

The patched images are the upstream v0.10.7 ones with Alpine's brotli upgraded
past CVE-2026-111497 (images/boutique-patched/). Drop this step, and the pins
file, once upstream ships a fixed release:
https://github.com/GoogleCloudPlatform/microservices-demo/issues/3613
"""

import pathlib
import re
import sys

DEFAULT_PINS = pathlib.Path(__file__).resolve().parent / "patched_images.txt"
MANIFEST_GLOB = "clusters/*/namespaces/online-boutique/{service}.yaml"
# "<registry>/<path>/<service>:<tag>@sha256:<64 hex>": a tag for people, a
# digest so the reference cannot move.
PIN_FMT = r"[\w.-]+(?:/[\w.-]+)+/{service}:[\w.-]+@sha256:[0-9a-f]{{64}}"
# The service's own image line, whatever registry, tag or digest it is at.
IMAGE_LINE_FMT = r"^(\s*image:\s*)\S*/{service}[:@]\S+$"
EXIT_USAGE = 2


def read_pins(path):
    if not path.exists():
        raise SystemExit(f"{path}: not found; run scripts/boutique-images.sh build first")
    pins = {}
    for number, line in enumerate(path.read_text().splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        fields = line.split()
        if len(fields) != 2:
            raise SystemExit(f"{path}:{number}: expected '<service> <image>'")
        service, image = fields
        if not re.fullmatch(PIN_FMT.format(service=re.escape(service)), image):
            raise SystemExit(
                f"{path}:{number}: '{image}' is not {service}'s image pinned as <name>:<tag>@sha256:<digest>"
            )
        if service in pins:
            raise SystemExit(f"{path}:{number}: {service} listed twice")
        pins[service] = image
    if not pins:
        raise SystemExit(f"{path}: no images listed; run scripts/boutique-images.sh build first")
    return pins


def patched_text(path, service, image):
    """Return (text, patched text) of one manifest with the service's image set."""
    # newline="": keep the file's line endings. A CRLF manifest then has no
    # matching image line and is refused rather than rewritten.
    with path.open(newline="") as f:
        text = f.read()
    pattern = re.compile(IMAGE_LINE_FMT.format(service=re.escape(service)), re.MULTILINE)
    if len(pattern.findall(text)) != 1:
        raise SystemExit(f"{path}: expected one image line for {service}")
    return text, pattern.sub(lambda m: m.group(1) + image, text)


def patch_repo(repo, pins):
    """Patch every pinned service in repo. Returns [(path, changed)]."""
    # Work out every edit before writing any, so a missing or unexpected
    # manifest leaves the repo untouched.
    edits = []
    for service, image in sorted(pins.items()):
        paths = sorted(repo.glob(MANIFEST_GLOB.format(service=service)))
        if not paths:
            raise SystemExit(f"{repo}: no {MANIFEST_GLOB.format(service=service)}")
        edits.extend((path, *patched_text(path, service, image)) for path in paths)
    for path, text, patched in edits:
        if patched != text:
            with path.open("w", newline="") as f:
                f.write(patched)
    return [(path, patched != text) for path, text, patched in edits]


def main(argv):
    if len(argv) not in (2, 3):
        print(__doc__, file=sys.stderr)
        return EXIT_USAGE
    repo = pathlib.Path(argv[1])
    pins = read_pins(pathlib.Path(argv[2]) if len(argv) == 3 else DEFAULT_PINS)
    for path, changed in patch_repo(repo, pins):
        print(f"{path.relative_to(repo)}{'' if changed else ' (already patched)'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
