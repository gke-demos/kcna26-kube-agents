# Follow-ups

Open work before KubeCon NA 2026. The first full run-through is due **Wed 11/4**; Thursday and
Friday are for re-runs and recording. Strike items through as they close.

## Gari

- [x] ~~Create the console's GitHub fine-grained PAT: repository `gke-demos/kcna26-fleet-gitops`
      only; Contents read/write, Pull requests read/write, Issues read, Metadata read. Save it as
      `~/.kcna26/github-pat`.
- [x] ~~Create the console's IAP OAuth client: Google Auth Platform in kcna-2026-demos, audience
      External (so gke.ninja accounts can sign in), Clients → Web application, redirect URI
      `https://iap.googleapis.com/v1/oauth/clientIds/<CLIENT_ID>:handleRedirect` (add it once the
      ID exists). Save the ID and secret as `~/.kcna26/oauth-client-id` and
      `~/.kcna26/oauth-client-secret`.
- [x] ~~Say go on the compliance and obtainability audits~~: run before the show; their ledgers are #3 and #4.
- [x] ~~Get the compute demo cluster created~~: `autoscale-arcade` joined kcna-2026-demos by 2026-11-14;
      kube-agents 0.24+ watches it without a restart.
- [ ] First full run-through in Slack per RUNBOOK §3–4; fill the timings in `prompts.md`.
- [ ] Record a backup clip per live segment (audit card and issue, alert → PR → merge, one prompt).
- [ ] Build the deck from `slides/`, with the backup clips in the demo slot.
- [ ] Booth: who staffs it and their Slack member IDs and Google accounts (allowlist and IAP),
      laptop, phone hotspot.
- [ ] Who is Slack member `U0CE89JDMQC` in `#platform-ops`? Allowlist or remove.
- [ ] Decide whether `kcna26-kube-agents` goes public.
- [x] ~~Say when Claude may clear `#platform-ops`~~: Gari asked for it repeatedly; clearing the bot's posts
      but the audit cards (`tools/clear_channel.py --keep audit`) is now a routine step after rehearsals
      and upgrades (UPGRADING.md 4d).

- [ ] Publish the console's OAuth app (Google Auth Platform → Audience → Publish app) so google.com
      and event.goog accounts can sign in.
- [x] ~~Patched Online Boutique images (CVE-2026-111497, README "Patched Online Boutique images")~~:
      built and pushed on 2026-12-04 (`v0.10.7-brotli1`, `brotli-libs` 1.2.1-r0 in all three),
      rolled out to staging and prod, and each fleet repo's `baseline` tag moved.
- [x] ~~Demo frontends off the public internet (`tools/clusterip_frontends.py`)~~: staging and prod
      fleet PRs merged, `boutique-stg`, `boutique-prod`, and `bank-prod` verified on ClusterIP, and
      both `baseline` tags moved.
- [x] ~~Redeploy `fleet-scope` on staging and prod to drop the removed storefront header links~~:
      built and pushed `9f905c5` (`sha256:41fbb850f64d`) via Cloud Build on 2026-12-05, rolled out
      to `kube-agents-stg` and `kube-agents-hub`, and verified `SCOPE_LINKS` without the removed
      storefront URLs.

## Claude

- [ ] Remove the patched-image override once upstream ships a fixed Online Boutique release
      ([microservices-demo#3613](https://github.com/GoogleCloudPlatform/microservices-demo/issues/3613)):
      bump `BOUTIQUE_TAG`, delete `images/boutique-patched/`, `scripts/boutique-images.sh`,
      `tools/patch_images.py` and `tools/patched_images.txt`, rebuild both baselines.
- [ ] Put `boutique-stg`'s pull access to `kcna-2026-demos/fleet-scope` in `terraform/staging`
      (granted by hand on 2026-12-04, beside the console's binding in `console.tf`).
- [ ] Run the compliance and obtainability audits; check they open fix PRs for the
      `cluster-admin` binding and the `frontend` PDB.
- [ ] Clear `#platform-ops` (`tools/clear_channel.py --keep audit`) and keep the agent board idle.
- [ ] Re-run the audits the night before each show day.
- [x] ~~Booth video~~: narrated 2.5-min walkthrough recorded headlessly (`video/`), in
      `gs://kcna-2026-demos-media/video/2026-11-03/` (readable by google.com, the demo accounts and
      garisingh@gke.ninja; open with https://storage.cloud.google.com/kcna-2026-demos-media/video/2026-11-03/fleet-scope-walkthrough-narrated.mp4).
      Booth laptops keep an offline copy: `gcloud storage cp gs://kcna-2026-demos-media/video/2026-11-03/*.mp4 .`
- [x] ~~The 3D console~~: live at https://kcna26.demo.gke.ninja behind IAP (google.com, every
      event.goog account, granted as its Workspace's primary domain `ett.goog`, garisingh@gke.ninja). Buttons: all of google.com, all of
      event.goog and garisingh@gke.ninja (`SCOPE_WRITERS` in `console/deploy/fleet-scope.yaml`).
- [x] ~~kube-agents 0.25.0~~: tried on a staging install (`kube-agents-stg` + `boutique-stg` in
      gke-demos-345619, `scripts/install-staging.sh`, `terraform/staging/`, its own Slack app and repo
      `kcna26-fleet-gitops-staging`), then kube-agents-hub upgraded in place on 2026-11-07. Prod
      rehearsals after the upgrade: bad image trigger → healthy in 4:21, OOM in 11:00. The console
      reads 0.25's alert-edited-into-report threads.
- [x] ~~Staging~~: kept for testing future upgrades before kube-agents-hub takes them. It shares the
      minter and LiteLLM Workload Identity principals with kube-agents-host (accepted). Its scheduled
      audits scan all of gke-demos-345619; the first runs at install cost about $20 in tokens, and
      after that it idles at a few dollars a day (0.26 on: audits slow to weekly after 7 days with
      no chat message, and stop after 14). To retire it: `terraform/staging` destroy, then the
      installer's uninstall for `kube-agents-stg` (its key rings stay; they cannot be deleted).
- [x] ~~kube-agents 0.31.0~~ on 2026-11-14, staging then prod (`scripts/upgrade.sh`). The agent's
      settings moved to chart values (`TF_VAR_extra_helm_values`): 0.26 replaces hand-added
      PlatformAgent env. Staging rehearsal: bad image → PR in 2:03, healthy in 3:12. The console
      reads 0.31's new first card post. The compute demo cluster (`autoscale-arcade`) joined
      kcna-2026-demos and has a Cluster Agent.
- [x] ~~kube-agents 0.33.0~~ on 2026-11-16, staging then prod. Rehearsals: staging PR in 2:23 and
      healthy in 3:02; prod 3:47 and 4:11 (its board was busy with drift and `autoscale-arcade`
      triages). Both installs now name their own project in `spec.scope.projects` (0.28 flags an
      implied scope).
- [ ] Prod watches the compute demo cluster `autoscale-arcade` and triages its failures into
      `#platform-ops` (it refuses the PRs: the fleet repo does not declare that cluster). Exclude it
      if the noise matters.
- [x] ~~Staging's scope~~: `install-staging.sh` passed its cluster exclusions as a flag only, so the
      first `upgrade.sh` run (2026-11-07) dropped them and staging covered all 20 clusters in
      gke-demos-345619 until 2026-11-14 (about 140 triages, mostly `ap-iap-testing`; no PRs: the
      agent refuses a workload its GitOps repo does not declare). Now in `install.env`, rewritten
      on every `install-staging.sh` run.
- [ ] Bus HA: since 0.34, changing `busReplicas` from 1 to 3 migrates an existing bus and keeps its data
      (writes freeze for a few minutes). Decide whether to migrate staging, then prod.
- [x] ~~kube-agents 0.35.0~~ on 2026-11-20, the first upgrade run strictly by UPGRADING.md (by the hourly
      watch, then Gari's go-ahead for prod). Plans: 0/1/0 on both. Rehearsals: staging PR 2:51, healthy 3:19;
      prod PR 3:20, healthy 3:34. Step 0 first stopped on a cluster staging had adopted (`substrate-live`);
      verify-install now notes that instead (2f490b5). Notes: ~/projects/scratch/kcna26-upgrade-0.35.0.notes.md.
- [x] ~~kube-agents 0.41.0~~ on 2026-11-26: staging 0.39.0 → 0.41.0, prod 0.35.0 → 0.41.0. Plans: 0/1/0 on both.
      Rehearsals: staging PR 3:10, healthy 3:45; prod PR 2:01, healthy 2:32. The 0.39.0 watch run stopped at 3d on
      `ProfileSupervisorForm=True` (the 0.37 latch, healthy), and its pin wasn't moved, which blocked the next two
      runs: pins now move at 3c/4b, verify-install prints known-healthy conditions as `info` (13fae84, e43c1d0).
      Notes: ~/projects/scratch/kcna26-upgrade-0.41.0.notes.md.
- [x] ~~kube-agents 0.48.0~~ on 2026-12-03: staging 0.42.0 → 0.48.0, prod 0.41.0 → 0.48.0. Plans: staging 2/1/0;
      prod 3/2/1 (the drift sink's publisher binding replaced with the same member, its project read deferred
      behind the Recommender API enable). Rehearsals: staging PR 3:09, healthy 3:50; prod PR 2:15, healthy 2:39.
      rehearse.sh now reads the console over a fresh port-forward; SlackConnected and ForgeConnected are info lines.
      Notes: ~/projects/scratch/kcna26-upgrade-0.48.0.notes.md.
- [x] ~~kube-agents 0.49.0~~ on 2026-12-04: plans 0/1/0 on both. Rehearsals: staging PR 3:16, healthy 3:43; prod
      PR 5:52, healthy 6:09 (four drift cards from the apply arrived just before the press). Prod's 4e `reset.sh`
      ran 17 s before the `baseline` tag moved to #32's commit, so it reverted #32 (re-added boutique-prod's
      `frontend-external`, bank-prod's frontend back to LoadBalancer); a second `reset.sh` restored it.
      Notes: ~/projects/scratch/kcna26-upgrade-0.49.0.notes.md.
- [x] ~~kube-agents 0.61.0~~ on 2026-12-17: staging 0.51.0 → 0.61.0, prod 0.49.0 → 0.61.0. Plans 1/2/0 on both
      (the 0.60 skill-call log metric created; cert-manager and kube-agents in place). The bus stepped NATS to 2.14.10
      (staging 240 s, prod 300 s). Rehearsals: staging PR 3:02, healthy 3:20; prod PR 3:25, healthy 4:07.
      verify-install knows the conditions 0.51-0.61 added; 3d no longer stops on a healthy one a reviewed row
      introduces; release_notes.py prints the newest release's own rows. Request redaction on by default (kept).
      Notes: ~/projects/scratch/kcna26-upgrade-0.61.0.notes.md.
- [x] ~~kube-agents 0.63.0~~ on 2026-12-21: staging 0.61.0 → 0.62.0 (2026-12-20) → 0.63.0, prod 0.61.0 → 0.63.0.
      Plans: staging 0/2/0 then 0/1/0, prod 0/2/0 (cert-manager and kube-agents in place). Rehearsals: staging
      (0.63) PR 4:00, healthy 4:30; prod PR 4:40, healthy 5:22. verify-install knows SinglePlatformAgent and
      ProvenancePolicy (0.62). rehearse.sh no longer dies of SIGPIPE (exit 141) in its PR wait. Prod's rehearsal
      was finished by hand after a GitHub GraphQL rate limit on the maintainer's login stopped the script.
      Notes: ~/projects/scratch/kcna26-upgrade-0.62.0.notes.md, ~/projects/scratch/kcna26-upgrade-0.63.0.notes.md.
- [x] ~~kube-agents 0.64.0~~ on 2026-12-22: staging and prod 0.63.0 → 0.64.0. Plans 0/1/0 on both (kube-agents
      in place); the bus gained two run-steps buckets (20 streams). Rehearsals: staging PR 3:54, healthy 4:29; prod
      PR 4:19, healthy 4:48. verify-install knows ClusterProfileAvailable (0.64, session route). The agent's
      kubectl is now 1.38, outside supported skew for the demo clusters (1.36; bank-prod 1.35); staging's incident
      on 1.36 triaged normally. Prod's rehearsal waited out a GitHub GraphQL limit on the maintainer's login.
      Notes: ~/projects/scratch/kcna26-upgrade-0.64.0.notes.md.
- [x] ~~kube-agents 0.67.0~~ on 2026-12-25: staging 0.64.0 → 0.65.0 (12-23) → 0.66.0 (12-24) → 0.67.0, prod
      0.64.0 → 0.67.0. Plans 0/1/0 each. Prod's credential proxy now requests 8Gi of ephemeral storage (was 2Gi;
      0.66). Rehearsals: staging (0.67) PR 3:14, healthy 3:52; prod PR 9:10, healthy 9:35, finished by hand after the
      GraphQL limit, its card queued six minutes right after the apply. Staging's 0.66 and 0.67 rehearsals also
      stopped on the limit and were re-run.
      Notes: ~/projects/scratch/kcna26-upgrade-0.6{5,6,7}.0.notes.md.
- [ ] The demo scripts (`rehearse.sh`, `reset.sh`, `preflight.sh`, `tools/release_notes.py`) call GitHub GraphQL on
      the maintainer's login, whose hourly budget other tools exhaust most days (2026-12-21 to 12-25). Move them to
      `gh api` REST calls, or find what spends the budget. Since 2026-12-26 `rehearse.sh` refuses to press on a
      low budget, and UPGRADING.md says how to finish a rehearsal by hand.
- [x] UPGRADING.md 3d (done 2026-12-26): a healthy condition that no upgrade row names (0.62's `ProvenancePolicy`) still stops the
      run. Let 3d accept a condition whose status and reason the operator's own condition descriptions
      (`k8s-operator/internal/controller/condition_docs.go` at the release tag) call healthy.
- [ ] `scripts/reset.sh` restores whatever `baseline` names when it runs. Have it refuse when `main` carries
      commits newer than the tag that are not incident triggers or agent fixes, so a change about to become the
      baseline is not reverted.
- [ ] `tools/clear_channel.py --keep audit` keeps every daily audit card and any drift alert whose text
      says "audit" (37 kept on 2026-11-20): keep only the newest card per audit stream.
- [ ] File the upstream kube-agents issues below once Gari agrees.

## Fixed on the way

- Bank of Anthos `contacts` OOM-killed itself under the load generator at upstream's 128Mi
  (31 restarts); `contacts` and `frontend` now get 256Mi in the baseline (tag moved).
- `trigger-badimage.sh` pushed `v0.10.700` on a second press; it now refuses.

## Upstream kube-agents issues found during the build

- A non-interactive install with only `--slack-bot-token`/`--slack-app-token` turns chat off;
  `--enable-slack` is needed and the Slack app guide does not mention it.
- The installer's KMS-key adoption runs `terraform import`, which fails while the state still
  holds a deleted cluster that has no endpoint; Terraform then hits `409 already exists`.
- After a restart, the event watcher alerts on the `kube-system` startup events it replays.
- Noise cards fill the background worker slots and queue a real incident's triage behind them.
