# kube-agents at KubeCon NA 2026

The kube-agents demo for the KubeCon NA 2026 talk and booth. A Platform Agent on
`kube-agents-hub` watches a small fleet. It audits the fleet overnight, diagnoses incidents live in
Slack, and fixes things only by opening pull requests on
[`gke-demos/kcna26-fleet-gitops`](https://github.com/gke-demos/kcna26-fleet-gitops), which Config
Sync applies once a human merges them.

| Cluster              | Runs                                        | Planted for the audits                                                       |
| -------------------- | ------------------------------------------- | ---------------------------------------------------------------------------- |
| `kube-agents-hub`    | kube-agents (`spec.mode: next`), Autopilot  | —                                                                            |
| `boutique-prod`      | Online Boutique v0.10.7 (three images to be patched, below) | `frontend` at 3 replicas with no PodDisruptionBudget                |
| `bank-prod`          | Bank of Anthos v0.6.11                      | app ServiceAccount bound to `cluster-admin`; `ledger-db` PDB that blocks drain; one minor behind REGULAR |
| compute demo cluster | another demo's workload, read by the agents | nothing; never a trigger target                                              |

Live incidents are commits to the fleet repo, the way a real bad change arrives: `trigger-oom.sh`
squeezes a service's memory, `trigger-badimage.sh` rolls out a tag that does not exist.

- [`RUNBOOK.md`](RUNBOOK.md): build, pre-talk checklist, talk script, booth guide.
- [`UPGRADING.md`](UPGRADING.md): moving both installs (staging, then prod) to a new kube-agents release, and verifying them.
- [`FOLLOWUPS.md`](FOLLOWUPS.md): open work before the show, by owner.
- [`prompts.md`](prompts.md): the vetted chat prompts and their measured times.
- [`slides/`](slides/): the architecture and roadmap diagrams.
- `terraform/`: the two workload clusters and Config Sync.
- `scripts/`: triggers, `break-something.sh`, `reset.sh`, `preflight.sh`, `contexts.sh`.
- [`console/`](console/README.md): fleet-scope, the 3D demo console, and how to run it against your own install.
- `tools/`: rebuilds the fleet repo's baseline from the pinned upstream apps.
- `images/boutique-patched/`: the patched Online Boutique images (below).

## Rebuilding the fleet repo baseline

```bash
tools/fetch_upstream.sh /tmp/upstream &&
  python3 -I tools/vendor_apps.py /tmp/upstream <fleet-repo-checkout> &&
  python3 -I tools/plant_defects.py <fleet-repo-checkout> &&
  python3 -I tools/patch_images.py <fleet-repo-checkout> &&   # the patched images, below
  python3 -I tools/clusterip_frontends.py <fleet-repo-checkout>   # ClusterIP-only frontends
# only if all five succeeded: commit, push, then move the tag:
git -C <fleet-repo-checkout> tag -f baseline && git -C <fleet-repo-checkout> push -f origin baseline
```

`reset.sh` and the console's reset restore `clusters/` to the `baseline` tag, so a baseline that
skips `patch_images.py` or `clusterip_frontends.py` puts the vulnerable upstream images or public
LoadBalancers back on the next reset.
`patch_images.py` reads the digests from `tools/patched_images.txt`, which the image build writes
(below). `clusterip_frontends.py` drops Online Boutique's `frontend-external` LoadBalancer Service
and switches Bank of Anthos's `frontend` Service to `ClusterIP` (both load generators hit
`frontend:80` in-cluster, and neither UI is shown in the demo).
Tests: `python3 -I tools/patch_images_test.py` and `python3 -I tools/clusterip_frontends_test.py`.

To reach either UI locally for debugging, port-forward to `svc/frontend`:

```bash
kubectl --context boutique-prod -n online-boutique port-forward svc/frontend 8080:80
kubectl --context bank-prod -n bank-of-anthos port-forward svc/frontend 8081:80
```

## Patched Online Boutique images

**Status:** built on 2026-12-04 as `v0.10.7-brotli1` (digests in `tools/patched_images.txt`), each
measured at `brotli-libs` 1.2.1-r0. Not rolled out yet ([`FOLLOWUPS.md`](FOLLOWUPS.md)): until each
fleet repo takes them, its cluster still runs upstream's images.

**What:** `adservice`, `currencyservice` and `paymentservice` move to derived images instead of
upstream's: `FROM` the upstream v0.10.7 image pinned by digest, plus an `apk upgrade` of its
brotli packages (and whatever those need). The container runs as the same user as upstream's.

**Why:** upstream v0.10.7 ships Alpine `brotli-libs` 1.2.0-r1, which has CVE-2026-111497 (fixed in
1.2.1-r0). v0.10.7 is upstream's latest release; the request for a fixed one is
[microservices-demo#3613](https://github.com/GoogleCloudPlatform/microservices-demo/issues/3613).
All eleven v0.10.7 images were checked on 2026-12-04: only these three install brotli. The other
Alpine images (`emailservice`, `loadgenerator`, `recommendationservice`) have no brotli package and
the rest are Debian or Ubuntu.

**How to rebuild:**

```bash
scripts/boutique-images.sh build                # docker on this host
scripts/boutique-images.sh build --cloud-build  # or Cloud Build in kcna-2026-demos
```

Each image is pushed to `us-central1-docker.pkg.dev/kcna-2026-demos/fleet-scope/<service>` only
after it reports every brotli package at 1.2.1-r0 or later and the upstream user. The script then
writes the pushed digests to `tools/patched_images.txt`; commit that file, then run
`tools/patch_images.py` on each fleet repo (it works on `boutique-prod` and `boutique-stg` alike)
and move its `baseline` tag. A tag is built once: set `TAG` (default `v0.10.7-brotli1`) to a new
value on a rebuild, or the script refuses.
`images/boutique-patched/bases.txt` lists the services and their upstream digests.

The incident demos are unaffected: the bad-image targets (`frontend`, `checkoutservice`,
`productcatalogservice`) stay on upstream images, and the OOM trigger changes memory only. Do not
add a patched service as a bad-image target: its reference is pinned by digest, so a tag change
would not break it. The trigger refuses, and a console test fails if the two lists overlap.

**When it goes away:** once upstream ships a release with brotli 1.2.1-r0 or later, bump
`BOUTIQUE_TAG` in `tools/fetch_upstream.sh`, delete `images/boutique-patched/`,
`scripts/boutique-images.sh`, `tools/patch_images.py` and `tools/patched_images.txt`, and rebuild
the baseline.
