#!/usr/bin/env bash
# Rehearse the bad-image incident end to end on staging or prod, for checking an
# upgrade: roll a workload out to a missing image tag, wait for the agent's fix
# PR, show its diff, merge it, wait for the rollout, and print the timings. On
# staging it presses the console's button and prints what the console recorded.
#
# Usage: rehearse.sh staging|prod [frontend|checkoutservice|productcatalogservice]
#   It merges the agent's PR itself. Pick a workload that has not broken in the
#   last 15 minutes, or the alert folds into that incident and no PR opens.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
readonly REPO_ROOT="$SCRIPT_DIR/.."
readonly NAMESPACE="online-boutique"
readonly DEFAULT_TARGET="checkoutservice"
readonly PR_POLL_SECONDS=15
readonly PR_TIMEOUT_SECONDS=900
readonly ROLLOUT_TIMEOUT="300s"
readonly STAGING_HUB="kube-agents-stg"
readonly STAGING_PORT=18085
readonly CONSOLE_HEADER="X-Fleet-Scope: 1"
readonly PORT_FORWARD_SETTLE_SECONDS=5
# REST calls that must be left on the gh login's hourly budget before the press. A
# run uses under 100; other tools share the login. Every call here is REST, because
# the GraphQL budget behind `gh pr` runs out most days.
readonly MIN_REST_REMAINING=1000

target_env="${1:-}"
target="${2:-$DEFAULT_TARGET}"
case "$target_env" in
  staging) repo="gke-demos/kcna26-fleet-gitops-staging" cluster="boutique-stg" hub="$STAGING_HUB" ;;
  prod) repo="gke-demos/kcna26-fleet-gitops" cluster="boutique-prod" hub="kube-agents-hub" ;;
  *)
    sed -n '2,10p' "$0"
    exit 2
    ;;
esac
# The agent's fix for this incident: its incident branch for this workload, touching
# only the workload's manifest. Anything else opened meanwhile is left alone.
readonly BRANCH_PREFIX="platform-agent/incident-$cluster-"
readonly MANIFEST="clusters/$cluster/namespaces/$NAMESPACE/$target.yaml"

# Booth mode merges the agent's PR by itself, which races this script's merge.
if kubectl --context "$hub" -n fleet-scope get deploy fleet-scope \
  -o jsonpath='{.spec.template.spec.containers[0].env[*].name}' 2>/dev/null | grep -qw SCOPE_AUTO_MERGE; then
  echo "refusing: booth mode is on for $target_env's console (scripts/console.sh booth off, with HUB_CONTEXT=$hub for staging)" >&2
  exit 1
fi

# Running out of calls after the press leaves the incident open. The headers of a
# real call are read, because the rate_limit endpoint has disagreed with them.
remaining="$(gh api -i "repos/$repo" 2>/dev/null | tr -d '\r' |
  awk 'tolower($1) == "x-ratelimit-remaining:" {print $2}')" || remaining=""
if [[ ! "$remaining" =~ ^[0-9]+$ ]]; then
  echo "refusing: cannot read $repo or the GitHub REST budget (used up, or gh failed); nothing was pressed" >&2
  exit 1
elif ((remaining < MIN_REST_REMAINING)); then
  echo "refusing: $remaining GitHub REST calls left, under $MIN_REST_REMAINING; it resets hourly; nothing was pressed" >&2
  exit 1
fi

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
secs() { date -u -d "$1" +%s; }
pf_pid=""
cleanup() { [[ -z "$pf_pid" ]] || kill "$pf_pid" 2>/dev/null || true; }
trap cleanup EXIT
# A port-forward left idle through the wait for the PR drops (0.48.0 run), so the
# events are read over a fresh one.
port_forward() {
  cleanup
  kubectl --context "$STAGING_HUB" -n fleet-scope port-forward svc/fleet-scope "$STAGING_PORT:80" >/dev/null 2>&1 &
  pf_pid=$!
  sleep "$PORT_FORWARD_SETTLE_SECONDS"
}

pressed="$(now)"
if [[ "$target_env" == staging ]]; then
  port_forward
  pressed="$(now)"
  curl -sf -X POST "http://localhost:$STAGING_PORT/api/actions/trigger-badimage" \
    -H "$CONSOLE_HEADER" -H "Origin: http://localhost:$STAGING_PORT" -H 'Content-Type: application/json' \
    -d "{\"target\":\"$target\"}"
  echo
else
  "$SCRIPT_DIR/trigger-badimage.sh" "$target"
fi
echo "pressed $pressed: $target on $cluster"

pr=""
deadline=$(($(date +%s) + PR_TIMEOUT_SECONDS))
while [[ -z "$pr" && $(date +%s) -lt $deadline ]]; do
  sleep "$PR_POLL_SECONDS"
  # A failed poll is retried: exiting here would leave the incident open.
  pr="$(gh api "repos/$repo/pulls?state=open&per_page=100" --jq '.[] | "\(.created_at) \(.number) \(.head.ref)"' |
    awk -v s="$pressed" -v p="$BRANCH_PREFIX" -v w="-$target-" \
      '$1 >= s && index($3, p) == 1 && index($3, w) > 0 && !found {print $1, $2; found = 1}')" || pr=""
done
[[ -n "$pr" ]] || {
  echo "no fix PR for $target on $repo within $PR_TIMEOUT_SECONDS s: check the channel and the board" >&2
  exit 1
}
pr_at="${pr%% *}" number="${pr##* }"
echo "PR #$number opened $pr_at ($(($(secs "$pr_at") - $(secs "$pressed"))) s after the press):"
# Merging names this commit, so nothing pushed after the check can go in with it.
head_sha="$(gh api "repos/$repo/pulls/$number" --jq .head.sha)"
files="$(gh api "repos/$repo/pulls/$number/files" --jq '.[].filename')"
[[ "$files" == "$MANIFEST" ]] || {
  echo "refusing to merge PR #$number: it touches [$(paste -sd' ' <<<"$files")], not only $MANIFEST; review it by hand" >&2
  exit 1
}
gh api "repos/$repo/pulls/$number/files" --jq '.[].patch' | grep -E '^[+-] ' || true
gh api -X PUT "repos/$repo/pulls/$number/merge" -f merge_method=merge -f sha="$head_sha" --silent
merged="$(now)"
kubectl --context "$cluster" -n "$NAMESPACE" rollout status "deploy/$target" --timeout="$ROLLOUT_TIMEOUT" >/dev/null
healthy="$(now)"
echo "merged $merged; healthy $healthy: $(($(secs "$healthy") - $(secs "$pressed"))) s from press to healthy"

if [[ "$target_env" == staging ]]; then
  echo "--- the console's events"
  port_forward
  node "$REPO_ROOT/tools/console_events.mjs" "ws://localhost:$STAGING_PORT/api/stream" "$pressed"
fi
