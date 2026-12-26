# Upgrading kube-agents on the demo installs

How to move the demo's two kube-agents installs to a new release and prove they still work. Written
so an agent can follow it without other context: every step has the command, what to expect, and
when to stop. Always staging first, then prod.

**Stop and ask the person you work for** before step 4 (prod), and wherever a step says STOP. Do not
work around a refusal from a script here: each one guards against something that went wrong before
(see "What has gone wrong before").

**How to run the commands.** Run everything from the root of this repository. Each command block
stands alone: shell variables do not carry from one block to the next, so where a block shows
`<RELEASE>`, write the release (for example `0.34.0`) into the command itself. Never pipe
`scripts/upgrade.sh` into another command: its exit code is the result, and a pipe hides it.

## The two installs

|                                  | Staging                                                          | Prod (the KubeCon demo)                                                                              |
| -------------------------------- | ---------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| GCP project                      | `gke-demos-345619` (shared with other demos)                     | `kcna-2026-demos`                                                                                    |
| Hub cluster / kubectl context    | `kube-agents-stg` (us-central1)                                  | `kube-agents-hub` (us-central1)                                                                      |
| Workload clusters / contexts     | `boutique-stg` (us-central1-b)                                   | `boutique-prod`, `bank-prod` (us-central1-b)                                                         |
| Other clusters the agent watches | none: every other cluster in the project is excluded             | `autoscale-arcade`, another demo's cluster, watched on purpose (read-only; never an incident target) |
| Fleet (GitOps) repo              | `gke-demos/kcna26-fleet-gitops-staging`                          | `gke-demos/kcna26-fleet-gitops`                                                                      |
| Slack channel                    | `#platform-ops-staging` (C0CFAPAV3HD), app `kube-agents-staging` | `#platform-ops` (C0CEZ07K39N), app `kube-agents`                                                     |
| Credentials and `install.env`    | `~/.kcna26/staging/`                                             | `~/.kcna26/`                                                                                         |
| gcloud                           | account `garisingh@gke.ninja` (`scripts/upgrade.sh` pins it)     | the same account, gcloud configuration `kcna26`                                                      |
| Console (fleet-scope)            | port-forward only (`--dev`)                                      | https://kcna26.demo.gke.ninja behind IAP                                                             |
| Chat                             | core-agent: session route, `cluster` AgentProfile (2026-12-05)   | Hermes: platform route                                                                               |

Both run `spec.mode: next`, Gemini 3.8 Flash on Vertex AI, and one NATS bus server. **Each install has
its own release**, its pin: `scripts/current-release.sh staging` and `scripts/current-release.sh prod`
print them (`RELEASE=` in `scripts/install-staging.sh` and `scripts/install-hub.sh`). Each pin moves
as soon as its install's apply succeeds (3c, 4b), so it always names what the install runs. Staging is often ahead while prod waits for a go-ahead.
That is normal: each install upgrades from its own release to the newest.

## 0. Prerequisites

Check each line before going on:

```bash
gcloud auth list --format='value(account)' | grep -x garisingh@gke.ninja
gcloud config configurations list --format='value(name)' | grep -x kcna26
gcloud projects describe gke-demos-345619 --account=garisingh@gke.ninja --format='value(projectId)'
gh auth status
gh api repos/gke-demos/kcna26-fleet-gitops --jq .permissions.push           # true: the rehearsal merges PRs
gh api repos/gke-demos/kcna26-fleet-gitops-staging --jq .permissions.push   # true
for f in install.env slack-bot-token github-pat; do test -s ~/.kcna26/$f && echo "prod $f ok"; done
for f in install.env slack-bot-token github-pat; do test -s ~/.kcna26/staging/$f && echo "staging $f ok"; done
kubectl config get-contexts -o name | grep -E '^(kube-agents-hub|boutique-prod|bank-prod|kube-agents-stg|boutique-stg)$'
command -v terraform jq node docker >/dev/null && echo tools ok
```

Missing contexts: `scripts/contexts.sh kcna-2026-demos` creates prod's three. Staging's two:

```bash
gcloud container clusters get-credentials kube-agents-stg --region us-central1 --project gke-demos-345619
kubectl config rename-context gke_gke-demos-345619_us-central1_kube-agents-stg kube-agents-stg
gcloud container clusters get-credentials boutique-stg --zone us-central1-b --project gke-demos-345619
kubectl config rename-context gke_gke-demos-345619_us-central1-b_boutique-stg boutique-stg
```

Then confirm both installs are healthy on the release each runs now, before changing anything:

```bash
scripts/verify-install.sh staging "$(scripts/current-release.sh staging)"
scripts/verify-install.sh prod "$(scripts/current-release.sh prod)"
```

Pass: exit 0. Every check line reads `ok`; `note` lines are information. `bus servers: 1` always
appears. A note naming **extra Cluster Agent profiles** on staging is a cluster another demo created
in gke-demos-345619 since staging's scope was last applied: staging's agent added it to the clusters
it watches (read-only; nothing is deployed on it). It is harmless, and step 3a excludes it as part
of this upgrade, so carry on. STOP if either exits non-zero: fix that first, because an upgrade on
top of a broken install hides the cause.

## 1. Review the release

```bash
scripts/current-release.sh staging; scripts/current-release.sh prod
gh api 'repos/gke-labs/kube-agents/releases?per_page=8' --jq '.[].tag_name'
python3 -I tools/release_notes.py <each release after the OLDER of the two, up to TARGET, e.g. 0.36.0 0.37.0>
```

Review from the older of the two installs' releases (usually prod's): prod jumps across every release
in between, while staging may have taken some of them already.

The script prints the entries an install can see, the entries marked breaking, and the upgrade
page's breaking-change rows for those releases. The newest release's own rows are not in the table
at its tag yet (they move there when the next release ships): the script prints them as `pending`
rows, read from `docs/upgrade-pending/` at that tag (before 0.53, the table's own `pending` rows). Read all of it, then:

- **Every upgrade-page row**: does it apply to a `next` install on GKE Autopilot with Slack? A row
  that names something this demo sets (agent env, scope, bus, model, Slack) needs action before the
  upgrade. Example: 0.26 replaced hand-added PlatformAgent env, so the agent's settings moved to
  chart values first.
- **Entries touching** the Slack messages (`gateway`, `slack`, `chat`, `a2a`), incidents
  (`incident-triage`, `event-watcher`, `kanban`), audits (`fleet-audit`), fix PRs (`platform`,
  `submit-suggestion`, `gitops`), the installer or the chart: read the PR
  (`gh api repos/gke-labs/kube-agents/pulls/<n> --jq .body`) when its title leaves the effect on this demo unclear.

Write down what you expect to change for this demo. STOP and ask if a change needs a decision (a
new default worth overriding, a setting to add) rather than a check.

## 2. Prepare

Fetch the release's scripts. `upgrade-<RELEASE>.sh` is what `scripts/upgrade.sh` runs;
`install-<RELEASE>.sh` is kept for a later re-install with `scripts/install-hub.sh` or
`scripts/install-staging.sh`, which pin the release.

```bash
gh api -H 'Accept: application/vnd.github.raw' \
  'repos/gke-labs/kube-agents/contents/upgrade.sh?ref=<RELEASE>' > ~/.kcna26/upgrade-<RELEASE>.sh
gh api -H 'Accept: application/vnd.github.raw' \
  'repos/gke-labs/kube-agents/contents/install.sh?ref=<RELEASE>' > ~/.kcna26/install-<RELEASE>.sh
cp ~/.kcna26/install-<RELEASE>.sh ~/.kcna26/staging/
chmod 600 ~/.kcna26/*.sh ~/.kcna26/staging/*.sh
grep -m1 '^BAKED_RELEASE_VERSION=' ~/.kcna26/upgrade-<RELEASE>.sh     # must print the release
```

Back up both installs' PlatformAgent and `install.env`:

```bash
b=~/.kcna26/backup-<RELEASE>; mkdir -p "$b"
kubectl --context kube-agents-hub -n kubeagents-system get platformagent platform-agent -o yaml > "$b/prod-platformagent.yaml"
kubectl --context kube-agents-stg -n kubeagents-system get platformagent platform-agent -o yaml > "$b/staging-platformagent.yaml"
cp ~/.kcna26/install.env "$b/prod-install.env"; cp ~/.kcna26/staging/install.env "$b/staging-install.env"
chmod -R go-rwx "$b"; ls "$b"
```

## 3. Staging

**3a. Refresh staging's cluster exclusions.** Staging shares its project with other demos' clusters
and excludes every one but its own two. A cluster added since the last run would be adopted by the
upgrade:

```bash
scripts/refresh-staging-scope.sh
```

It prints `ok` when the list is current, or rewrites the `SCOPE_EXCLUDE_CLUSTERS` line in
`~/.kcna26/staging/install.env` and says what changed. `scripts/upgrade.sh staging` refuses to run
while the list is out of date.

**3b. Plan.**

```bash
scripts/upgrade.sh staging <RELEASE> --plan > /tmp/stg-plan.log 2>&1; echo "exit $?"
sed 's/\x1b\[[0-9;]*m//g' /tmp/stg-plan.log | grep -E 'refusing|Target Image|GKE Target|state backend|Plan:|will be|must be'
```

`exit 2` means the plan has changes (normal); `exit 0` means nothing would change; `exit 1` means it
failed or refused: read the end of `/tmp/stg-plan.log`. Check the lines against "Reading the plan"
below. The `Target Image Tag` must be the release, and the state backend must be
`gs://gke-demos-345619-kube-agents-tfstate/kube-agents/kube-agents-stg`. STOP on a destroy, a
replacement, or anything in another project.

**3c. Apply.**

```bash
scripts/upgrade.sh staging <RELEASE> > /tmp/stg-apply.log 2>&1; echo "exit $?"
sed 's/\x1b\[[0-9;]*m//g' /tmp/stg-apply.log | grep -E 'refusing|Plan:|Apply complete|Upgrade Complete|Error|✗'
```

Pass: `exit 0`, `Apply complete!` with the same counts as the plan, and `Upgrade Complete!`. The chat
setup checklist printed after it is the installer's generic reminder; nothing in it is new. STOP on
any other result.

On a pass, pin staging's release at once, even if a later step stops the run: set
`readonly RELEASE="<RELEASE>"` in `scripts/install-staging.sh` and check that
`scripts/current-release.sh staging` prints it. Step 3h commits it.

**3d. Verify.**

```bash
scripts/archive-drift-cards.sh kube-agents-stg
scripts/verify-install.sh staging <RELEASE>
```

Pass: `verify-install.sh` exits 0. An `info` line is a condition known to be healthy
(`ProfileSupervisorForm=True` from 0.37, `InferenceKeysServed=True` from 0.40, `SlackConnected=True` and
`ForgeConnected=True` from 0.43, `ScopeResolved=True` from 0.51); the same condition reading False is a `FAIL`. A `note` naming a condition is one
`verify-install.sh` does not know: read its message
(`kubectl --context kube-agents-stg -n kubeagents-system get platformagent platform-agent -o yaml`,
under `status.conditions`). If an upgrade-page row you read in step 1 introduces that condition and
the status and reason are the ones the row calls healthy, it is information: add it to `INFO_TRUE`
in `scripts/verify-install.sh` (with the release, in the comment above it), re-run the check, and
carry on; 3h commits it. If no row names it, look it up in the operator's own descriptions:

```bash
gh api -H 'Accept: application/vnd.github.raw' \
  'repos/gke-labs/kube-agents/contents/k8s-operator/internal/controller/condition_docs.go?ref=<RELEASE>' | grep -A3 '<CONDITION>'
```

When they call that status and reason healthy, treat it the same way, and say in the comment that no row
names it (0.62's `ProvenancePolicy`). Otherwise STOP to ask whether it needs an `install.env` setting, as 0.28's
`ScopeUndeclared` did (`SCOPE_PROJECTS`). `Ready=False` right after an apply is the rollout: re-run a
minute later. So is `pods not running` naming a `platform-agent-scope-publisher-*` pod in
`ContainerCreating` (0.66): re-run once it has completed. `A2ABusServerVersion=False` (`Stepping`) right after an apply is the bus stepping its
NATS server one version at a time, a few minutes per step: re-run once it reads `Current`.
`HopStuck` is a STOP. An "extra Cluster Agent profiles" note right after 3a excluded a cluster is expected:
the agent drops that profile at its hourly reconcile.

**3e. Rehearse an incident.**

```bash
scripts/rehearse.sh staging frontend > /tmp/stg-rehearse.log 2>&1; echo "exit $?"; cat /tmp/stg-rehearse.log
```

The workload can also be `checkoutservice` or `productcatalogservice`; pick one that has not broken
in the last 15 minutes, or the alert folds into that incident and no PR opens. The script first checks
the GitHub REST budget of the `gh` login, which other tools share, and refuses before pressing
anything when it is low: it resets hourly, so wait and run it again. Then it presses the
console's "Roll out a missing image tag" button, waits for the agent's fix PR (only its incident
branch for that workload, touching only that workload's manifest), prints its diff, merges it, waits
for the rollout, prints the timings, then the events the console recorded.

Pass: `exit 0`; a one-line image revert; healthy within about 5 minutes of the press; console events
in this order, each keyed `boutique-stg/<workload>`: `action`, `alert`, `triage` notes,
`triage_report`, `pr_opened`, `pr_merged`. The printout can miss an event the console has recorded
(0.65 lost `pr_merged`). Before calling one missing, read the stream again:

```bash
kubectl --context kube-agents-stg -n fleet-scope port-forward svc/fleet-scope 18085:80 >/dev/null 2>&1 & pf=$!
sleep 5; node tools/console_events.mjs ws://localhost:18085/api/stream <PRESSED_TIME>; kill $pf
```

If it stopped on `API rate limit already exceeded` after the press, the incident is still open: go to
"Finishing a rehearsal by hand". STOP if it exits non-zero for any other reason. Read `#platform-ops-staging` and the board:
`kubectl --context kube-agents-stg -n kubeagents-system exec deploy/platform-agent-gateway -c platform-agent -- env HERMES_HOME=/opt/data/profiles/platform hermes kanban list`.

**3f. If the console's events are wrong** (no `triage_report`, notes read as `chat`, events without a
key), the release changed the bot's Slack messages. STOP and say so; the fix is code:

1. Capture the thread with the staging bot token (`~/.kcna26/staging/slack-bot-token`;
   `conversations.history` and `conversations.replies` on C0CFAPAV3HD).
2. Fix `console/internal/signals/` with a test built from the real message; in `console/`, run
   `go test ./...` and `node --test web/js/*.test.js`; commit.
3. Build and deploy to staging. `console.sh build` ends with a `tag: <TAG>` line; pass that tag:
   ```bash
   scripts/console.sh build
   HUB_CONTEXT=kube-agents-stg CRED_DIR=~/.kcna26/staging CONSOLE_MANIFEST=console/deploy/fleet-scope-staging.yaml scripts/console.sh deploy --dev <TAG>
   ```
4. Repeat 3e on another workload until it passes.

**3g. Clean up staging.**

```bash
FLEET_REPO=gke-demos/kcna26-fleet-gitops-staging scripts/reset.sh
scripts/archive-drift-cards.sh kube-agents-stg
```

**3h. Record staging's release.** The pin moved at 3c; commit `scripts/install-staging.sh` with any
script or doc fixes from the run
(`chore: staging runs kube-agents <RELEASE>`) and push to `main`. Staging is now ahead of prod until
step 4.

## 4. Prod

STOP: report the staging results (plan counts, verification, rehearsal timings, any console change)
and get a go-ahead for prod.

**4a. Plan.**

```bash
scripts/upgrade.sh prod <RELEASE> --plan > /tmp/prod-plan.log 2>&1; echo "exit $?"
sed 's/\x1b\[[0-9;]*m//g' /tmp/prod-plan.log | grep -E 'refusing|Target Image|GKE Target|state backend|Plan:|will be|must be'
```

The state backend must be `gs://kcna-2026-demos-kube-agents-tfstate/kube-agents/kube-agents-hub`,
and the plan should have staging's shape. STOP on a destroy, a replacement, or any change staging's
plan did not have. Prod may jump more releases than staging did in this run (it upgrades from its own
release); step 1 reviewed them all, so the plan's shape is still the check.

**4b. Apply and verify.**

```bash
scripts/upgrade.sh prod <RELEASE> > /tmp/prod-apply.log 2>&1; echo "exit $?"
sed 's/\x1b\[[0-9;]*m//g' /tmp/prod-apply.log | grep -E 'refusing|Plan:|Apply complete|Upgrade Complete|Error|✗'
scripts/archive-drift-cards.sh kube-agents-hub
scripts/verify-install.sh prod <RELEASE>
```

Pass as for staging (3c, 3d). On a passing apply, pin prod's release at once:
`readonly RELEASE="<RELEASE>"` in `scripts/install-hub.sh` (check: `scripts/current-release.sh prod`).

**4c. Console.** Only if 3f changed the console: deploy the same tag to prod (behind IAP, not
`--dev`), then check the public URL still answers with IAP's sign-in redirect:

```bash
scripts/console.sh deploy <TAG>
curl -s -o /dev/null -w '%{http_code}\n' https://kcna26.demo.gke.ninja/     # 302
```

**4d. Rehearse.** The apply's drift triage cards hold the worker slots an incident needs, so sweep
them again first. `rehearse.sh` refuses to run while booth mode is on.

```bash
scripts/archive-drift-cards.sh kube-agents-hub
scripts/rehearse.sh prod productcatalogservice > /tmp/prod-rehearse.log 2>&1; echo "exit $?"; cat /tmp/prod-rehearse.log
```

The workload can also be `frontend` or `checkoutservice`. Pass: `exit 0`, a one-line revert merged,
the workload healthy within about 6 minutes. Right after an apply the agent's card can wait for a
worker slot (six minutes on 0.67.0, healthy at 9:35): when it is late, compare the card's `created`
and `promoted` times on the board (`hermes kanban show <card>`) and record the wait. If the script stops
on the GitHub rate limit, see "Finishing a rehearsal by hand". The prod console is behind IAP, so no console events
are printed for prod.

**4e. Clean up prod.**

```bash
scripts/reset.sh                                  # clusters/ back to the baseline tag; incident PRs closed
scripts/archive-drift-cards.sh kube-agents-hub    # drift cards keep arriving for a few minutes
python3 -I tools/clear_channel.py --keep audit    # the bot's posts in #platform-ops, except the audit cards
scripts/preflight.sh
```

The preflight's audit-freshness check fails while the install is idle (see "Audits on an idle
install"); every other line must be `ok`.

## 5. Record

1. Check both pins (moved at 3c and 4b): `scripts/current-release.sh staging` and
   `scripts/current-release.sh prod` print the release.
2. RUNBOOK: add the release and the date to the "Installed:" line, and anything the release changed
   about running the demo.
3. FOLLOWUPS: one checked item with the date, the plan counts and both rehearsals' timings, plus open
   items for anything deferred.
4. Commit (`chore: both installs run kube-agents <RELEASE>`) and push to `main`.

## Verifying the whole demo

The rehearsal covers the live incident path. Before a show, or after a release that touched audits
or chat, also check on prod. STOP and ask before running the audits: each costs model tokens and
posts a card to `#platform-ops`.

- **Audits.** Run the two the talk uses by hand, then confirm each rewrote its existing ledger issue
  (same number) and kept the open fix PRs. Each takes 10–20 minutes.
  ```bash
  for job in compliance-audit obtainability-audit; do
    kubectl --context kube-agents-hub -n kubeagents-system exec deploy/platform-agent-gateway \
      -c platform-agent -- env HERMES_HOME=/opt/data/profiles/platform hermes cron run "$job"
  done
  gh issue list -R gke-demos/kcna26-fleet-gitops --label agent:audit --state open
  gh pr list -R gke-demos/kcna26-fleet-gitops --state open
  ```
- **The other incidents.** `scripts/trigger-oom.sh emailservice` (alerts about 6 minutes after the
  push), and the console's "Make a service unschedulable" and "Reset the demo" buttons.
- **Chat.** The RUNBOOK's two talk prompts, typed by a person in `#platform-ops`; the bot token cannot
  post as a person.
- **Booth mode.** Not with `rehearse.sh` (it refuses while booth mode is on, and merges PRs itself):
  ```bash
  scripts/console.sh booth on 60s
  scripts/trigger-badimage.sh checkoutservice
  ```
  Then watch the fleet repo: the agent's PR should be merged about 60 seconds after it opens, by
  the console (its merge commit carries `Pressed-by: auto-merge`). Then turn it off and check:
  ```bash
  scripts/console.sh booth off
  kubectl --context kube-agents-hub -n fleet-scope get deploy fleet-scope -o jsonpath='{.spec.template.spec.containers[0].env[*].name}'
  ```
  The list must not contain `SCOPE_AUTO_MERGE`. Finish with `scripts/reset.sh`.

## Finishing a rehearsal by hand

When `rehearse.sh` dies on the GitHub rate limit after its `pressed` line, the workload stays broken
until the agent's PR is merged. Do not press again: that opens a second incident. Wait for the hourly
reset if these calls are refused too. `<REPO>` is the install's fleet repo, `<CLUSTER>` is `boutique-stg` or
`boutique-prod`.

1. Find the agent's PR, opened after the press on a branch that starts with
   `platform-agent/incident-<CLUSTER>-` and names the workload. It normally takes 3 to 5 minutes:
   ```bash
   gh api 'repos/<REPO>/pulls?state=open' --jq '.[] | "\(.number) \(.created_at) \(.head.ref)"'
   ```
2. Check that it touches only `clusters/<CLUSTER>/namespaces/online-boutique/<WORKLOAD>.yaml`, and only the
   image line, back to the working tag. STOP if it does anything else.
   ```bash
   gh api repos/<REPO>/pulls/<N>/files --jq '.[] | .filename, .patch'
   ```
3. Merge it and wait for the rollout:
   ```bash
   gh api -X PUT repos/<REPO>/pulls/<N>/merge -f merge_method=merge --jq .merged; date -u +%FT%TZ
   kubectl --context <CLUSTER> -n online-boutique rollout status deploy/<WORKLOAD> --timeout=300s; date -u +%FT%TZ
   ```
4. Work out the timings from the `pressed` line, on staging read the console's events (3e), and judge
   both by the step's pass line. Record that it was finished by hand.

If no PR opens within 15 minutes, STOP. `scripts/reset.sh` puts the workload back once the budget resets
(for staging, with `FLEET_REPO` as in 3g).

## The release watch

A Claude Code scheduled job on the maintainer's workstation looks for new releases, runs steps 0 to 3
on staging, and stops before prod. Its schedule is `47 6,8,12,18 * * *` (UTC; it fires up to 30 minutes
late), around the 06:00 to 07:00 UTC release time. For each release it keeps
`~/projects/scratch/kcna26-upgrade-<RELEASE>.started`, which stops a second run, and
`kcna26-upgrade-<RELEASE>.notes.md`, whose last line is `Status: done` or `Status: stopped`.

- **It expires 30 days after it is created.** The current one was created on 2026-12-26 and ends about
  2027-01-25. To renew it, ask Claude Code, in a session on that workstation, for a durable recurring job
  with this schedule and the prompt below, then delete the old job.
- **A stopped or interrupted run is not resumed by the watch.** It reports that run each time, and later
  releases wait. Read its notes, tell Claude to resume from the step they name, and end the notes with
  `Status: done`.

The prompt:

```text
Kube-agents release watch for the kcna26 demo, four checks a day around the ~06:00 UTC release time (set up 2026-11-18 at Gari's request; refreshed 2026-12-26: a stopped run is reported first, and GitHub is read over REST). Repository: <path of this repository>
1. Find the newest release (by version) that has a ~/projects/scratch/kcna26-upgrade-*.started marker, and read the last line of its .notes.md. If that file is missing or its last line is not `Status: done`, that run is stopped, interrupted or still going: reply with one line naming the release, where it stands (from the last section of the notes) and that it waits for Gari, and stop. Do this even when staging already runs that release, and do not resume the run.
2. From the repository's root, run `scripts/current-release.sh staging` (STAGING) and `scripts/current-release.sh prod` (PROD), then `gh api repos/gke-labs/kube-agents/releases/latest --jq .tag_name` for the newest release NEW. If a command fails, reply with one line saying which one and why, and stop. If NEW is not newer than STAGING, stop and reply with one line: "no new kube-agents release for staging (latest NEW; prod on PROD)". Do nothing else.
3. NEW is newer than STAGING. If ~/projects/scratch/kcna26-upgrade-NEW.started exists, that run already went: reply with one line saying where it stands (from the last section of its notes) and that it waits for Gari, and stop.
4. Otherwise create the marker file, then upgrade by following the repository's UPGRADING.md STRICTLY and ONLY as written, from step 0 through step 3 (staging, including 3h), with RELEASE=NEW. Each install upgrades from its own release, as the doc says. Run commands from the repository's root. Do not use knowledge from outside the doc to fill gaps: when the doc is unclear, wrong, missing a value, or a command fails in a way the doc does not cover, write it down in ~/projects/scratch/kcna26-upgrade-NEW.notes.md (what step, what happened, what you had to decide) and follow any STOP the doc gives. Obey every STOP in the doc: at a STOP, write the reason in the notes file, end the file with the line `Status: stopped`, and end the run with a summary for Gari. Never start step 4 (prod): it needs Gari's explicit go-ahead.
5. At the end of step 3, write the staging results (plan counts, verify-install output, rehearsal timings and console events, any console change) and the list of doc problems into the notes file, end it with the line `Status: done`, and reply with that summary, ending with: "Prod (step 4) waits for your go-ahead."
```

## Reading the plan

| In the plan                                                                               | Meaning                                  | Action                                                                                      |
| ----------------------------------------------------------------------------------------- | ---------------------------------------- | ------------------------------------------------------------------------------------------- |
| `helm_release.kube_agents will be updated in-place` (or `kube_agents[0]`, 0.35 on)        | The upgrade itself                       | Expected                                                                                    |
| `helm_release.cert_manager[0] … in-place`                                                 | The chart bumped cert-manager            | Expected                                                                                    |
| Minter `google_kms_crypto_key` / `google_service_account` in-place (labels, description)  | Per-install ownership markers (0.28 on)  | Expected                                                                                    |
| `google_logging_project_sink.drift_audit` in-place (filter)                               | The drift detector's filter changed      | Expected on prod                                                                            |
| `module.gke_cluster.terraform_data.create_after` in-place (`input`)                       | An ordering anchor; no cloud resource    | Expected (0.42)                                                                             |
| `recommender.googleapis.com` service and `roles/recommender.viewer` for the agent created | Audits cite GKE Recommender (0.48)       | Expected once                                                                               |
| `drift_pubsub[0]…sink_writer must be replaced`, its `member` known after apply            | Same binding, its project read deferred  | Expected once on prod (0.48): check the member is the project's `gcp-sa-logging` agent      |
| `google_logging_metric.profile_skill_calls[0] will be created`                            | Counts profile tasks' skill calls (0.60) | Expected once: `<cluster>-profile-worker-reported-skill-calls` in the install's own project |
| Any `will be destroyed` or `must be replaced`                                             | Something leaves the install             | STOP                                                                                        |
| A resource in the other install's project, or the other install's state backend           | Wrong install                            | STOP                                                                                        |

A destroy has so far always meant a setting missing from `install.env`. Report which resources and
which variable they depend on; do not apply a plan with a destroy you cannot explain.

## Audits on an idle install

kube-agents 0.26 and later slow every model-run scheduled job (the audits) to weekly after 7 days
with no chat message from a person, and stop them after 14. A chat message to the agent wakes the
schedule; `hermes cron run` is never held. So a quiet install's audits go stale on purpose, and the
preflight's freshness check fails. Before a show, run them by hand (above, and RUNBOOK section 2).

## Rollback

Not rehearsed. kube-agents' path back is the previous release's `upgrade.sh` against the same
`install.env`: fetch it as in step 2, then `scripts/upgrade.sh <install> <PREVIOUS> --plan`. It stops
before applying when the move undoes a breaking change and names the commits. From 0.37 the operator
latches `ProfileSupervisorForm=True` and moves the bus's task terminals to a subject releases before
0.37 do not read, so going back below 0.37 after the latch is not a clean move; STOP and ask before
re-running it with `--allow-breaking-downgrade`. The backups from step 2 hold the PlatformAgent and
`install.env` as they were. The site's rollback page is canonical:
https://gke-labs.github.io/kube-agents/deploy/rollback/.

## What has gone wrong before

- **Settings passed only as installer flags are lost.** The release's `upgrade.sh` re-renders the
  install from `install.env` alone. A missing `MODEL_PROVIDER` planned the destruction of the Vertex
  AI gateway's identity (2026-11-07); missing `SCOPE_EXCLUDE_CLUSTERS` let staging adopt all 20
  clusters in gke-demos-345619 for a week (2026-11-07 to 11-14). `scripts/upgrade.sh` refuses an
  `install.env` without `MODEL_PROVIDER`, `VERTEX_LOCATION`, `MODEL_DEFAULT_NAME`, `SCOPE_PROJECTS`,
  `TF_VAR_extra_helm_values` and, for staging, an up-to-date `SCOPE_EXCLUDE_CLUSTERS`.
- **The installer's checkout holds a state backend.** kube-agents' `install.sh` keeps its Terraform
  backend in its checkout (`~/kube-agents` unless run from inside one). A staging dry run from prod's
  checkout planned prod's state for replacement (2026-11-07); `scripts/install-staging.sh` runs from
  `~/kcna26-staging/kube-agents` for that reason. The release's `upgrade.sh`, which
  `scripts/upgrade.sh` runs, works in a temporary clone and derives the backend from the project and
  cluster, so for upgrades the check is the plan's "state backend" line.
- **The agent's env belongs to the chart.** Since 0.26 the chart replaces entries added to the
  PlatformAgent's `spec.deployment.env`. The auto-PR and fold-in settings live in
  `TF_VAR_extra_helm_values`; `scripts/tune-agent.sh` only checks them.
- **Drift noise.** The apply runs under a person's account, so the drift detector files a triage card
  for each object it touches (13 after one apply). They fill the worker slots an incident needs:
  sweep with `scripts/archive-drift-cards.sh`, more than once.
- **Leftover failed pods.** The first upgrade left two failed `platform-agent-a2a-provision-*` attempts
  from while the bus restarted; the Job itself completed. Deleting the failed pods of a completed Job
  is safe.
- **GitHub's rate limit.** `gh pr`, `gh issue`, `gh release` and `gh repo clone` use GraphQL: 5,000 calls an
  hour for the whole login, which other tools used up on 2026-12-21 to 12-25. It stopped rehearsals after
  the press and left workloads broken. Since 2026-12-26 the scripts use REST (`gh api`) and plain
  `git clone`; keep it that way in new ones. REST has an hourly budget too, so `rehearse.sh` checks it.
- **The bus's server count.** New installs get three NATS servers (0.29 on). Until 0.34 an existing
  bus could not change its count (the operator reported `A2ABusConversionRefused`); since 0.34,
  changing `busReplicas` migrates it and keeps its data, freezing writes for a few minutes. Both
  installs still run one server: migrating is a decision, not part of an upgrade.
- **The console parses the bot's Slack messages**, so a release can move them: 0.24 edited the alert
  into its report, 0.31 posted a card first as its mark and step alone. Step 3e's console events
  catch this.
