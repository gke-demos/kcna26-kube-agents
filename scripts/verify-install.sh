#!/usr/bin/env bash
# Verify a kube-agents install after an upgrade (UPGRADING.md, "Verify"). Prints
# one line per check, "ok" or "FAIL", plus advisory "note" lines, and exits
# non-zero if any check failed.
#
# Usage: verify-install.sh staging|prod RELEASE     e.g. verify-install.sh staging 0.33.0
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
readonly NAMESPACE="kubeagents-system"
readonly AGENT_DEPLOYMENT="platform-agent-gateway"
readonly AGENT_CONTAINER="platform-agent"
readonly A2A_GATEWAY="platform-agent-a2a-gateway"
readonly OPERATOR="kube-agents-controller-manager"
readonly PROFILES_DIR="/opt/data/profiles"
readonly IMAGE_REPO_PREFIX="ghcr.io/gke-labs/kube-agents/"
readonly MODEL="gemini-3.8-flash"
# Conditions that are expected True; anything else True is reported as a note.
readonly HEALTHY_TRUE="Ready BusCredentialsReady BusProvisioned A2AIdentityMapApplied DispatcherCeiling DispatcherJobMode GatewayElected BusStreamsPresent"
# Latched True from 0.37 once every bus reader runs the release's images: profile
# task terminals use the six-token supervisor subject. False (ReaderNotOnReleaseImage)
# means a reader runs another image, and later releases stop reading the old subject.
readonly SUPERVISOR_FORM="ProfileSupervisorForm"
readonly SUPERVISOR_FORM_SINCE="0.37.0"
# Known-healthy conditions: True prints as info, anything else fails; absent is
# fine. InferenceKeysServed (0.40+): the LiteLLM pods admit the operator-minted
# caller keys. SlackConnected (0.43+): the A2A gateway's Socket Mode is up.
# ForgeConnected (0.43+): the GitOps repository answers the broker. ScopeResolved
# (0.51+): the scope publisher resolved the explicit SCOPE_PROJECTS scope.
# ProxyProfileMapLoaded (0.57+): every proxy replica loaded the AgentProfile
# identity map. ScopeClustersListed (0.61+): the resolved scope keeps its clusters.
# A2ABusServerVersion (0.54+): every bus server runs the operator's NATS version;
# False/Stepping is the walk after an upgrade (wait), HopStuck is a failure.
# A2ACapBucketHealthy (0.56+): the capability bucket is under 80% full and keeps
# the provisioning Job's settings.
# SinglePlatformAgent (0.62+): True/Single, the only PlatformAgent in the cluster.
# ProvenancePolicy (0.62+): True/ProvenancePolicyInPlace, the AgentSchedule
# provenance admission policy is in the cluster as shipped (no upgrade row names it).
# ClusterProfileAvailable (0.64+, session route): True/ClusterProfileReady, the cluster
# AgentProfile's card is published.
readonly INFO_TRUE="InferenceKeysServed SlackConnected ForgeConnected ScopeResolved ProxyProfileMapLoaded ScopeClustersListed A2ABusServerVersion A2ACapBucketHealthy SinglePlatformAgent ProvenancePolicy ClusterProfileAvailable"
# Informational either way: on the session route, True means the session cap is
# fitted below maxSessions to a one-server bus's TASKS stream (4 sessions at 110).
readonly INFO_ANY="SessionCapFitted"
readonly SESSION_ROUTE="session"
readonly PROFILES_NAMESPACE="kubeagents-system-profiles"

target="${1:-}" release="${2:-}"
case "$target" in
  staging)
    ctx="kube-agents-stg"
    slack_user="kubeagentsstaging"
    profiles="cluster-gke-demos-345619-boutique-stg-us-central1-b cluster-gke-demos-345619-kube-agents-stg-us-central1"
    ;;
  prod)
    ctx="kube-agents-hub"
    slack_user="kubeagents"
    profiles="cluster-kcna-2026-demos-autoscale-arcade-us-central1 cluster-kcna-2026-demos-bank-prod-us-central1-b cluster-kcna-2026-demos-boutique-prod-us-central1-b cluster-kcna-2026-demos-kube-agents-hub-us-central1"
    ;;
  *)
    sed -n '2,7p' "$0"
    exit 2
    ;;
esac
[[ -n "$release" ]] || {
  echo "usage: verify-install.sh staging|prod RELEASE" >&2
  exit 2
}

failed=0
ok() { echo "ok    $*"; }
bad() {
  echo "FAIL  $*"
  failed=1
}
note() { echo "note  $*"; }
k() { kubectl --context "$ctx" -n "$NAMESPACE" "$@"; }

cr="$(k get platformagent platform-agent -o json 2>/dev/null)" || {
  bad "cannot read the PlatformAgent on $ctx"
  exit 1
}
observed="$(jq -r '.status.observedVersion // empty' <<<"$cr")"
[[ "$observed" == "$release" ]] && ok "observedVersion $observed" || bad "observedVersion ${observed:-<unset>}, want $release"
ready="$(jq -r '.status.conditions[]? | select(.type == "Ready") | .status' <<<"$cr")"
[[ "$ready" == "True" ]] && ok "Ready" || bad "Ready=${ready:-<unset>} (wait a minute after an apply, then re-run)"
while IFS=$'\t' read -r type status reason; do
  [[ -z "$type" ]] && continue
  if [[ "$type" == "$SUPERVISOR_FORM" ]]; then
    [[ "$status" == "True" ]] && echo "info  condition $type=True ($reason): latched, expected from $SUPERVISOR_FORM_SINCE" ||
      bad "condition $type=$status ($reason): a bus reader is not on the release's image; read its message"
  elif [[ " $INFO_ANY " == *" $type "* ]]; then
    echo "info  condition $type=$status ($reason)"
  elif [[ " $INFO_TRUE " == *" $type "* ]]; then
    [[ "$status" == "True" ]] && echo "info  condition $type=True ($reason)" ||
      bad "condition $type=$status ($reason): read its message"
  elif [[ " $HEALTHY_TRUE " == *" $type "* ]]; then
    [[ "$status" == "True" ]] || bad "condition $type=$status ($reason)"
  elif [[ "$status" == "True" ]]; then
    note "condition $type=True ($reason): read its message (kubectl get platformagent -o yaml)"
  fi
done < <(jq -r '.status.conditions[]? | [.type, .status, .reason] | @tsv' <<<"$cr")
supervisor_form="$(jq -r --arg t "$SUPERVISOR_FORM" '.status.conditions[]? | select(.type == $t) | .status' <<<"$cr")"
if [[ -z "$supervisor_form" ]] && [[ "$(printf '%s\n' "$SUPERVISOR_FORM_SINCE" "$release" | sort -V | head -1)" == "$SUPERVISOR_FORM_SINCE" ]]; then
  bad "condition $SUPERVISOR_FORM absent on $release (still rolling out: re-run in a minute)"
fi
note "bus servers: $(jq -r '.status.busReplicas // "?"' <<<"$cr")"

# core-agent: chat on the session route, and the AgentProfiles its sessions delegate to.
route="$(jq -r '.spec.harness.tuning.defaultRoute // "platform"' <<<"$cr")"
if [[ "$route" == "$SESSION_ROUTE" ]]; then
  cap="$(jq -r '.status.effectiveSessionCap // 0' <<<"$cr")"
  ((cap > 0)) && ok "session route (core-agent chat), $cap sessions at once" ||
    bad "session route with no session cap (status.effectiveSessionCap $cap): chat falls back to the platform agent"
else
  note "chat on the $route route (Hermes)"
fi
while IFS=$'\t' read -r name card; do
  [[ -z "$name" ]] && continue
  [[ "$card" == "True" ]] || bad "AgentProfile $name: card not published (CardPublished=$card)"
  pool="$(kubectl --context "$ctx" -n "$PROFILES_NAMESPACE" get deploy -l "kubeagents.x-k8s.io/agentprofile=$name" \
    -o jsonpath='{range .items[*]}{.metadata.name}={.status.readyReplicas}/{.spec.replicas} {end}' 2>/dev/null)"
  [[ "$card" == "True" ]] && ok "AgentProfile $name (core-agent): card published; warm pools ${pool:-none}"
done < <(k get agentprofiles -o json |
  jq -r '.items[] | [.metadata.name, ((.status.conditions // [])[] | select(.type == "CardPublished") | .status)] | @tsv')

for d in "$OPERATOR" "$AGENT_DEPLOYMENT" "$A2A_GATEWAY"; do
  image="$(k get deploy "$d" -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null)"
  [[ "$image" == "$IMAGE_REPO_PREFIX"*":$release" ]] && ok "$d on $release" || bad "$d image ${image:-<missing>}"
done

if HUB_CONTEXT="$ctx" "$SCRIPT_DIR/tune-agent.sh" >/dev/null; then
  ok "agent settings (auto-PR, 15-minute fold-in)"
else
  bad "agent settings: run HUB_CONTEXT=$ctx scripts/tune-agent.sh"
fi

model="$(k get configmap litellm-config -o jsonpath='{.data.config\.yaml}' 2>/dev/null | grep -m1 -o 'vertex_ai/[a-z0-9.-]*')"
[[ "$model" == "vertex_ai/$MODEL" ]] && ok "model $model" || bad "model ${model:-<none>}, want vertex_ai/$MODEL"

# The A2A gateway runs two replicas with an elected leader; read every pod, since
# `logs deploy/…` picks one and it may be the standby.
slack_lines=""
for pod in $(k get pods -o name 2>/dev/null | grep "/$A2A_GATEWAY-"); do
  slack_lines+="$(k logs "$pod" -c gateway 2>/dev/null | grep '"slack connected"')"
done
if grep -q "\"user\":\"$slack_user\"" <<<"$slack_lines"; then
  ok "Slack connected as $slack_user"
else
  bad "no 'slack connected' as $slack_user in the A2A gateway's log"
fi

# The install's own clusters must have profiles. An extra one is a cluster the
# agent adopted from its project since the scope was last applied (another demo
# created it): harmless, so a note. Staging's next upgrade excludes it (step 3a).
have="$(k exec "deploy/$AGENT_DEPLOYMENT" -c "$AGENT_CONTAINER" -- ls "$PROFILES_DIR" 2>/dev/null | grep '^cluster-' | sort)"
want="$(tr ' ' '\n' <<<"$profiles" | sort)"
missing="$(comm -13 <(echo "$have") <(echo "$want") | paste -sd' ' -)"
extra="$(comm -23 <(echo "$have") <(echo "$want") | paste -sd' ' -)"
if [[ -z "$missing" ]]; then
  ok "Cluster Agent profiles: all $(wc -l <<<"$want") expected"
else
  bad "Cluster Agent profiles missing: $missing"
fi
if [[ -n "$extra" ]]; then
  if [[ "$target" == staging ]]; then
    note "extra Cluster Agent profiles (clusters adopted since the scope was last applied): $extra; UPGRADING.md step 3a excludes them (if 3a already ran in this upgrade, the agent drops them at its hourly reconcile)"
  else
    note "extra Cluster Agent profiles (new clusters in kcna-2026-demos, which prod watches by design): $extra"
  fi
fi

stuck="$(k get pods --no-headers 2>/dev/null | awk '$3 != "Running" && $3 != "Completed" {print $1" "$3}')"
if [[ -z "$stuck" ]]; then
  ok "every pod Running or Completed"
else
  bad "pods not running: $(tr '\n' ';' <<<"$stuck") (a failed attempt of a Job that then Completed can be deleted)"
fi

exit "$failed"
