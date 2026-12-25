# Runbook

All commands run from this repository's root with `PROJECT` set to the demo project (`kcna-2026-demos`). Scripts
assume the kubeconfig contexts `scripts/contexts.sh` creates.

## 1. Build (once)

Prerequisites, none of which needs the project:

- **GitHub App** `kube-agents-platform-agent` (fallback `kcna26-platform-agent` if the name is
  taken), owned by `gke-demos` (org Settings → Developer settings → GitHub Apps). Its name is what
  the audience sees on every PR, as `<slug>[bot]`.
  - Permissions: Contents, Pull requests and Issues read/write. Webhook off.
  - Installable on this account only. Installed on `kcna26-fleet-gitops` only.
  - Generate a private key and keep the `.pem` outside every repo (e.g. `~/.kcna26/app.pem`). The
    App ID is not a credential.
  - At install, `--github-pem-path` imports the key into Cloud KMS. Delete the `.pem` once it has
    (needs `go` 1.21+ and KMS admin on the install host). See the kube-agents
    [token minter guide](https://gke-labs.github.io/kube-agents/deploy/token-minter/).
- **Slack workspace "Cymbal" and app**:
  - Create the app from [`slack/app-manifest.yaml`](slack/app-manifest.yaml) (Create New App → From
    a manifest).
  - Generate the app token (`xapp-…`, scope `connections:write`). Install to the workspace for the
    bot token (`xoxb-…`). Keep both under `~/.kcna26/`, outside every repo.
  - Create `#platform-ops`, `/invite @kube-agents`, and copy its Channel ID.
  - Collect the member IDs of everyone who will drive the demo.
  - Full detail: [Slack app setup](https://gke-labs.github.io/kube-agents/install/slack-app/).
  - The staging install gets its own app from
    [`slack/app-manifest-staging.yaml`](slack/app-manifest-staging.yaml), the same steps with
    `#platform-ops-staging`, `/invite @kube-agents-staging` and the tokens under
    `~/.kcna26/staging/`.
- **Fleet repo** `gke-demos/kcna26-fleet-gitops` (public) at its `baseline` tag.

Then, in the project (`kcna-2026-demos`). Run gcloud under a configuration whose account owns the
project; the scripts honour `CLOUDSDK_ACTIVE_CONFIG_NAME` (the build used one named `kcna26`).

```bash
export PROJECT=kcna-2026-demos CLOUDSDK_ACTIVE_CONFIG_NAME=kcna26
scripts/bootstrap-project.sh $PROJECT        # APIs + gs://$PROJECT-tfstate

# Workload clusters + Config Sync, in us-central1-b (us-central1-a was stocked out on
# 2026-11-02). bank-prod starts one minor behind.
cd terraform
terraform init -backend-config=bucket=$PROJECT-tfstate
GOOGLE_CLOUD_QUOTA_PROJECT=$PROJECT terraform apply -var project_id=$PROJECT \
  -var bank_prod_master_version=$(../scripts/lagging-version.sh $PROJECT)
cd ..

# kube-agents on the hub, pinned to one release. Reads its credentials from ~/.kcna26 and
# keeps the generated install.env (alert ceilings raised for the booth) there too.
scripts/install-hub.sh --dry-run
scripts/install-hub.sh
scripts/contexts.sh $PROJECT

# Merged fixes land in ~30s instead of waiting up to 5 minutes behind the broken apply.
scripts/tune-config-sync.sh

# Checks the agent's demo settings: the triage opens its recommended fix as a PR itself (a
# human still merges), and a repeat break within 15 minutes folds into its incident. They are
# chart values in install.env's TF_VAR_extra_helm_values line, which install-hub.sh writes.
scripts/tune-agent.sh

# The console, at https://kcna26.demo.gke.ninja behind IAP (needs ~/.kcna26/github-pat and
# the OAuth client files). Use `build --cloud-build` on hosts without local docker, and
# `deploy --keep-secrets` when redeploying with the cluster Secrets already in place.
scripts/console.sh build
scripts/console.sh deploy <tag>
scripts/console.sh gateway
```

`install-hub.sh` passes `--enable-slack` explicitly: a non-interactive install with only the
Slack tokens turns chat off.

Only allowlisted Slack members can give the agent instructions. To add booth staff, append their
member IDs to `SLACK_ALLOWED_USERS` in both `~/.kcna26/install.env` and `install-hub.sh`, and
re-run it; the installer refuses a flag that disagrees with `install.env`.

Scope defaults to the install's own project, which holds all four clusters. Confirm the Platform
Agent has scaffolded a Cluster Agent for each (`boutique-prod`, `bank-prod`, the compute cluster):

```bash
kubectl --context kube-agents-hub exec -n kubeagents-system deploy/platform-agent-gateway \
  -c platform-agent -- ls /opt/data/profiles
```

Since 0.24 the event watcher rescans that list, so a cluster that joins later (the compute
demo cluster, `autoscale-arcade`, did on 2026-11-14) is watched without a restart. Check:

```bash
kubectl --context kube-agents-hub logs -n kubeagents-system deploy/platform-agent-gateway \
  -c agent-api-auth | grep 'watching .* cluster(s)'   # expect every cluster
```

Then smoke-test once: `scripts/trigger-oom.sh`, wait for the alert, `scripts/reset.sh`.

Install troubleshooting from the first build (2026-11-02, release 0.23.0):

- **GCE stockout.** `us-central1-a` and, briefly, the `us-central1` region could not place
  nodes. Delete a cluster left in `ERROR` before re-running; the installer adopts an existing
  cluster and fails against one that serves no API.
- **KMS key `409 already exists` on a re-run.** The installer imports the key it created before
  Terraform runs; that import fails while KMS is still propagating, or while the state still
  holds a deleted cluster. Re-run once the cluster exists. Until then `github-token-minter`
  crashloops with `PermissionDenied` on the key.
- **Helm `context deadline exceeded`** on the first apply: Autopilot was still adding nodes.
  Re-run.

`INCIDENT_TRIAGE_OPEN_PULL_REQUEST` is on: the agent opens its recommended fix as a PR by
itself, and the human-in-the-loop moment is the merge.

Installed: release `0.23.0` on 2026-11-02; `0.25.0` on 2026-11-07; `0.31.0` on 2026-11-14; `0.33.0` on
2026-11-16; `0.35.0` on 2026-11-20 (the first upgrade run strictly by `UPGRADING.md`); `0.41.0` on 2026-11-26 (staging
had taken 0.36 and 0.39); `0.48.0` on 2026-12-03 (staging had taken 0.42); `0.49.0` on 2026-12-04; `0.61.0` on 2026-12-17 (staging had taken 0.50 and 0.51); `0.63.0` on 2026-12-21 (staging had taken 0.62); `0.64.0` on 2026-12-22; `0.67.0` on 2026-12-25 (staging had taken 0.65 and 0.66), each upgraded in place after
the staging install passed the same incidents. Since 0.57 LiteLLM masks credential patterns and e-mail addresses in
requests to the model. Staging's chat runs on core-agent (session route, `cluster` AgentProfile) since 2026-12-05; prod's on Hermes. Since 0.62 a session-route message on Slack (staging) gets a status line, `⏳ submitted…` to `⚙️ working` to `✅`, above its answer. The A2A gateway runs two replicas with an elected leader (0.26 on).
The bus runs one NATS server; since 0.34 `busReplicas` can migrate it to three, keeping its data (not done yet).

**Upgrading** (staging first, then prod), with the verification and the whole-demo check: [`UPGRADING.md`](UPGRADING.md). Scheduled audits slow to weekly after 7 days with no chat message to the agent and stop after 14 (kube-agents 0.26+); before a show, re-run them by hand (section 2).

### Patched Online Boutique images (CVE-2026-111497)

`adservice`, `currencyservice` and `paymentservice` move to images built here, not upstream's: the
upstream v0.10.7 image with Alpine `brotli-libs` upgraded from 1.2.0-r1 to 1.2.1-r0 or later. Built
on 2026-12-04 (`v0.10.7-brotli1`, on Cloud Build); not rolled out yet (FOLLOWUPS). Step 1 below is
for a rebuild.
Upstream has no fixed release yet
([microservices-demo#3613](https://github.com/GoogleCloudPlatform/microservices-demo/issues/3613)).
What, why and removal: [`README.md`](README.md#patched-online-boutique-images).

Rolling out a build, staging first:

1. `scripts/boutique-images.sh build` (needs docker; `build --cloud-build` needs the Cloud Build
   API in kcna-2026-demos). It refuses to push an image that still reports brotli below 1.2.1-r0,
   and refuses a `TAG` that already exists. Commit the `tools/patched_images.txt` it writes.
2. Both clusters' nodes must be able to pull from `kcna-2026-demos/fleet-scope`. `boutique-prod`'s
   node account reads every repository in its project. `boutique-stg`'s
   (`kcna26-stg-nodes@gke-demos-345619`) was granted `roles/artifactregistry.reader` on that one
   repository by hand on 2026-12-04; it is not in `terraform/staging` yet (FOLLOWUPS).
3. Staging: `python3 -I tools/patch_images.py <kcna26-fleet-gitops-staging checkout>`, open a PR,
   merge it, and check the three Deployments roll out and stay Ready on `boutique-stg`. Then move
   that repo's `baseline` tag to the merge commit.
4. Prod: the same on `kcna26-fleet-gitops`, outside show hours. Move its `baseline` tag in the same
   sitting: until the tag moves, `scripts/preflight.sh` reports `clusters/` off baseline and any
   reset puts the upstream images back.
5. Confirm the finding clears: the three Deployments' pods report the patched digests
   (`kubectl --context <cluster> -n online-boutique get pods -o jsonpath='{..imageID}'`), and the
   scanner drops CVE-2026-111497 for them on its next scan.

### Demo frontends (ClusterIP only)

Neither storefront UI is shown in the demo, so both apps stay off the public internet:
`tools/clusterip_frontends.py` removes Online Boutique's `frontend-external` LoadBalancer Service
and changes Bank of Anthos's `frontend` Service to `ClusterIP` (port 80). Both load generators talk
to `frontend:80` inside the cluster.

To inspect a UI locally without exposing it:

```bash
# Online Boutique (prod or staging)
kubectl --context boutique-prod -n online-boutique port-forward svc/frontend 8080:80
kubectl --context boutique-stg -n online-boutique port-forward svc/frontend 8080:80

# Bank of Anthos (prod)
kubectl --context bank-prod -n bank-of-anthos port-forward svc/frontend 8081:80
```

Then open `http://localhost:8080` or `http://localhost:8081`.

## 2. Pre-stage the audits

The night before each show day (they also run on their own schedule, but the cost audit is weekly):

```bash
for job in compliance-audit obtainability-audit fleet-wide-cost-analysis; do
  kubectl --context kube-agents-hub exec -n kubeagents-system deploy/platform-agent-gateway \
    -c platform-agent -- env HERMES_HOME=/opt/data/profiles/platform hermes cron run "$job"
done
```

Each takes 10–22 minutes. Afterwards the fleet repo should have one `agent:audit` issue per audit
and at least two `platform-agent/fix-*` PRs (the `cluster-admin` binding and the `frontend` PDB).
Do not merge them; they are what the talk shows.

## 3. Before the talk (T-30 min)

- [ ] `scripts/reset.sh`, then `scripts/preflight.sh` passes. If it reports cards on the agent
      board, let them finish or archive them (`hermes kanban list` / `hermes kanban archive <id>`
      in the `platform-agent` container, `HERMES_HOME=/opt/data/profiles/platform`). Background
      cards share a few worker slots, and an incident queued behind them waits.
- [ ] `python3 -I tools/clear_channel.py --keep audit`: removes the bot's earlier alerts and
      drift notes and keeps the audit cards. Then open `#platform-ops`.
- [ ] Do nothing by hand on any cluster from here on: every manual change raises a drift alert.
- [ ] Booth mode off (`scripts/console.sh booth off`): on stage, a person merges the fix.
- [ ] Browser tabs: the compliance audit issue, the `cluster-admin` fix PR, the fleet repo's PR
      list.
- [ ] Terminal: large font, in this repo, `scripts/trigger-oom.sh` typed but not run.
- [ ] Backup clips loaded and tested in the slide deck (one per live segment).
- [ ] Phone hotspot on and joined once.
- [ ] Notifications off everywhere.

## 4. Talk script (~12 min)

| t     | Do                                                                                                                                                       | Say (gist)                                                                                       |
| ----- | -------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| T-15  | **At the start of the talk, before the first slide**, run `scripts/trigger-oom.sh`. The alert takes about 6 minutes (Config Sync, three OOM restarts, the watcher's 2-minute settle) and the triage several more. | (silent)                                                                                         |
| 0:00  | Demo starts.                                                                                                                                             | "When I walked on stage I merged a memory tune-up to the shop. We'll come back to it."          |
| 0:30  | Slide: the fleet.                                                                                                                                        | Three clusters, two apps, one GitOps repo. The agents can read everything and change nothing.   |
| 1:30  | Slack: the audit card. Open the compliance issue, then the `cluster-admin` fix PR.                                                                         | It audited the fleet overnight, filed one ledger issue per audit, and opened fixes for the criticals. |
| 3:00  | Ask prompt 1.                                                                                                                                            | Ask it about its own findings.                                                                  |
| 4:30  | The alert has landed and the triage report is in its thread. Read the diagnosis and click the recommended (highlighted) option button. The "PR opened" card appears; open the diff. | Diagnosis came from the Cluster Agent on boutique-prod, which is read-only. The fix is a PR.   |
| 6:30  | Merge the PR. Show the pod go Ready (console or `kubectl get pods -w`).                                                                                   | A human merged it, Config Sync applied it. That's the only way anything changes.               |
| 8:00  | Ask prompt 2.                                                                                                                                            | Ad-hoc questions across the fleet.                                                             |
| 10:00 | Slide: how it's built.                                                                                                                                   | See `slides/architecture.md`.                                                                   |
| 11:00 | Slide: where it's going.                                                                                                                                 | See `slides/roadmap.md`.                                                                        |

If the triage report is not in the alert's thread by 4:30, do prompt 2 first, then come back. If it still
hasn't by 8:00, play the incident backup clip.

After the talk: `scripts/reset.sh`.

## 5. Booth

- An attract loop (the narrated video) plays on the big screen. The live station is a laptop
  signed in to https://kcna26.demo.gke.ninja with a demo account, plus Slack.
- **Visitor flow:**
  1. The visitor presses a "Break something" button in the console. **Prefer "Push a bad
     image"**: it alerts in about 15 s; an OOM takes 5–6 minutes (the watcher's crash-loop
     debounce). The tracker card follows every step.
  2. The Cluster Agent reports in 1–2 minutes and opens its recommended fix as a PR by itself
     (`scripts/tune-agent.sh`); open the thread drawer ("View thread ›") to show the diagnosis.
  3. Merge the PR from its link in the feed and watch the workload heal (about 30 s), or leave it.
     While the agent writes the fix (a few minutes), the tracker's PR step shows its latest note.
  4. Press "Reset the demo" (closes the PR if unmerged, restores the baseline).
- **Vary the workload between visitors.** A workload that breaks the same way again within
  about 15 minutes is folded into its open incident: no new alert, no new triage. The target
  pickers default to different services; rotate through them.
- Run `scripts/preflight.sh` at the start of each shift.
- **Unstaffed stretches:** `scripts/console.sh booth on` merges the agent's incident PRs 60 s
  after they open (`booth on 2m` for longer), so a visitor sees the whole loop without anyone
  there. `scripts/console.sh booth off` hands merging back. Any `console.sh deploy` turns it off.
- **If Slack or the agent is down,** keep the attract loop on and say so; don't debug at the
  booth. Ping the on-call channel.
