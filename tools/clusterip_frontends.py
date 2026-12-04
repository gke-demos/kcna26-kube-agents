#!/usr/bin/env python3
"""Keep demo frontends off the public internet (ClusterIP only).

Usage: clusterip_frontends.py <fleet-repo-dir>

Run after vendor_apps.py and plant_defects.py. Works on any cluster directory,
so the same step serves both the prod and staging fleet repos, and running it
twice changes nothing:

  clusters/*/namespaces/online-boutique/frontend.yaml
    Drops the `frontend-external` LoadBalancer Service and verifies that the
    `frontend` ClusterIP Service remains intact.

  clusters/*/namespaces/bank-of-anthos/frontend.yaml
    Changes the `frontend` Service from `type: LoadBalancer` to
    `type: ClusterIP`, keeping the same name and port.

Refuses any manifest not in the expected shape without modifying any file.
"""

import pathlib
import re
import sys

BOUTIQUE_FRONTEND_GLOB = "clusters/*/namespaces/online-boutique/frontend.yaml"
BANK_FRONTEND_GLOB = "clusters/*/namespaces/bank-of-anthos/frontend.yaml"
DOC_SEPARATOR = re.compile(r"^---[ \t]*\n", re.MULTILINE)
KIND_LINE = re.compile(r"^kind:[ \t]*(\S+)[ \t]*$", re.MULTILINE)
METADATA_BLOCK = re.compile(r"^metadata:[ \t]*\n((?:[ \t]+.*\n?)*)", re.MULTILINE)
METADATA_NAME = re.compile(r"^  name:[ \t]*(\S+)[ \t]*$", re.MULTILINE)
SERVICE_TYPE_LINE = re.compile(r"^(  type:[ \t]*)(\S+)[ \t]*$", re.MULTILINE)
ANY_LOADBALANCER = re.compile(r"^\s*type:\s*LoadBalancer\b", re.MULTILINE)
EXIT_USAGE = 2


def read_lf_text(path):
    """Read path preserving line endings and refusing CRLF manifests."""
    with path.open(newline="") as f:
        text = f.read()
    if "\r" in text:
        raise SystemExit(f"{path}: unexpected CRLF line endings")
    return text


def parse_docs(path, text):
    """Split a multi-document YAML manifest into [(kind, name, doc_text)]."""
    if not text.strip():
        raise SystemExit(f"{path}: empty manifest")
    parsed = []
    for index, doc in enumerate(DOC_SEPARATOR.split(text), 1):
        if not doc.strip():
            raise SystemExit(f"{path}: empty YAML document #{index}")
        kinds = KIND_LINE.findall(doc)
        metas = METADATA_BLOCK.findall(doc)
        if len(kinds) != 1 or len(metas) != 1:
            raise SystemExit(f"{path}: document #{index} missing unique kind/metadata")
        names = METADATA_NAME.findall(metas[0])
        if len(names) != 1:
            raise SystemExit(f"{path}: document #{index} missing unique metadata.name")
        parsed.append((kinds[0], names[0], doc))
    return parsed


def service_type(path, name, doc):
    """Return the unique spec.type value of a Service document."""
    matches = SERVICE_TYPE_LINE.findall(doc)
    if len(matches) != 1:
        raise SystemExit(f"{path}: Service/{name} expected one '  type:' line")
    return matches[0][1]


def updated_boutique_frontend(path):
    """Return (original, updated) for an Online Boutique frontend.yaml."""
    text = read_lf_text(path)
    docs = parse_docs(path, text)

    frontend_svcs = [doc for kind, name, doc in docs if (kind, name) == ("Service", "frontend")]
    if len(frontend_svcs) != 1:
        raise SystemExit(f"{path}: expected one Service/frontend")
    if service_type(path, "frontend", frontend_svcs[0]) != "ClusterIP":
        raise SystemExit(f"{path}: Service/frontend must be ClusterIP")

    external_svcs = [
        doc for kind, name, doc in docs if (kind, name) == ("Service", "frontend-external")
    ]
    if len(external_svcs) > 1:
        raise SystemExit(f"{path}: expected at most one Service/frontend-external")
    if len(external_svcs) == 1:
        if service_type(path, "frontend-external", external_svcs[0]) != "LoadBalancer":
            raise SystemExit(f"{path}: Service/frontend-external expected type LoadBalancer")

    kept = [
        doc for kind, name, doc in docs if (kind, name) != ("Service", "frontend-external")
    ]
    updated = "---\n".join(kept)
    if ANY_LOADBALANCER.search(updated):
        raise SystemExit(f"{path}: unexpected LoadBalancer Service remains")
    return text, updated


def updated_bank_frontend(path):
    """Return (original, updated) for a Bank of Anthos frontend.yaml."""
    text = read_lf_text(path)
    docs = parse_docs(path, text)

    frontend_indices = [
        i for i, (kind, name, _) in enumerate(docs) if (kind, name) == ("Service", "frontend")
    ]
    if len(frontend_indices) != 1:
        raise SystemExit(f"{path}: expected one Service/frontend")

    idx = frontend_indices[0]
    svc_doc = docs[idx][2]
    svc_type = service_type(path, "frontend", svc_doc)
    if svc_type == "LoadBalancer":
        new_svc = SERVICE_TYPE_LINE.sub(r"\1ClusterIP", svc_doc, count=1)
    elif svc_type == "ClusterIP":
        new_svc = svc_doc
    else:
        raise SystemExit(
            f"{path}: Service/frontend expected type LoadBalancer or ClusterIP, got {svc_type}"
        )

    out_docs = [new_svc if i == idx else doc for i, (_, _, doc) in enumerate(docs)]
    updated = "---\n".join(out_docs)
    if ANY_LOADBALANCER.search(updated):
        raise SystemExit(f"{path}: unexpected LoadBalancer Service remains")
    return text, updated


def patch_repo(repo):
    """Convert demo frontend Services to ClusterIP only. Returns [(path, changed)]."""
    boutique_paths = sorted(repo.glob(BOUTIQUE_FRONTEND_GLOB))
    bank_paths = sorted(repo.glob(BANK_FRONTEND_GLOB))
    if not boutique_paths and not bank_paths:
        raise SystemExit(
            f"{repo}: no frontend.yaml found matching {BOUTIQUE_FRONTEND_GLOB} or {BANK_FRONTEND_GLOB}"
        )

    # Compute every edit before writing any file so a malformed manifest leaves
    # the repo untouched.
    edits = []
    for path in boutique_paths:
        edits.append((path, *updated_boutique_frontend(path)))
    for path in bank_paths:
        edits.append((path, *updated_bank_frontend(path)))

    for path, original, updated in edits:
        if updated != original:
            with path.open("w", newline="") as f:
                f.write(updated)
    return [(path, updated != original) for path, original, updated in edits]


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return EXIT_USAGE
    repo = pathlib.Path(argv[1])
    for path, changed in patch_repo(repo):
        print(f"{path.relative_to(repo)}{'' if changed else ' (already ClusterIP)'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
