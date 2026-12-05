#!/usr/bin/env bash
# Copyright 2026 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Unit tests for scripts/console.sh flag parsing and secret/build dispatch.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONSOLE_SH="$SCRIPT_DIR/console.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

STUB_BIN="$TMP_ROOT/bin"
LOG_FILE="$TMP_ROOT/calls.log"
APPLIED_FILE="$TMP_ROOT/applied.yaml"
mkdir -p "$STUB_BIN"

cat >"$STUB_BIN/gcloud" <<'EOF'
#!/usr/bin/env bash
echo "gcloud $*" >>"$TEST_LOG"
EOF

cat >"$STUB_BIN/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker $*" >>"$TEST_LOG"
EOF

cat >"$STUB_BIN/kubectl" <<'EOF'
#!/usr/bin/env bash
echo "kubectl $*" >>"$TEST_LOG"
for ((i = 1; i <= $#; i++)); do
  arg="${!i}"
  if [[ "$arg" == "-f" ]]; then
    next_i=$((i + 1))
    next="${!next_i}"
    if [[ "$next" == "-" ]]; then
      cat >>"$TEST_APPLIED"
    fi
  fi
done
if [[ "$*" == *" get secret fleet-scope-slack"* ]]; then
  if [[ "${TEST_MISSING_SLACK:-false}" == "true" ]]; then
    echo 'Error from server (NotFound): secrets "fleet-scope-slack" not found' >&2
    exit 1
  fi
fi
if [[ "$*" == *" get secret fleet-scope-github"* ]]; then
  if [[ "${TEST_MISSING_GITHUB:-false}" == "true" ]]; then
    echo 'Error from server (NotFound): secrets "fleet-scope-github" not found' >&2
    exit 1
  fi
fi
EOF

chmod +x "$STUB_BIN/gcloud" "$STUB_BIN/docker" "$STUB_BIN/kubectl"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

reset_logs() {
  : >"$LOG_FILE"
  : >"$APPLIED_FILE"
}

run_console() {
  PATH="$STUB_BIN:$PATH" \
    TEST_LOG="$LOG_FILE" \
    TEST_APPLIED="$APPLIED_FILE" \
    CRED_DIR="$TMP_ROOT/nonexistent-creds" \
    "$CONSOLE_SH" "$@"
}

# 1. Default build uses local docker buildx.
reset_logs
run_console build >/dev/null
grep -q '^gcloud auth configure-docker us-central1-docker.pkg.dev --quiet$' "$LOG_FILE" ||
  fail "default build did not configure docker auth"
grep -q '^docker buildx build --platform linux/amd64 -t us-central1-docker.pkg.dev/kcna-2026-demos/fleet-scope/fleet-scope:' "$LOG_FILE" ||
  fail "default build did not invoke docker buildx"
if grep -q '^gcloud builds submit' "$LOG_FILE"; then
  fail "default build unexpectedly invoked Cloud Build"
fi

# 2. build --cloud-build uses gcloud builds submit and does not invoke docker.
reset_logs
IMAGE_PROJECT=test-proj run_console build --cloud-build >/dev/null
grep -q '^gcloud builds submit .* --project test-proj --config .*/console/cloudbuild.yaml --substitutions _IMAGE=us-central1-docker.pkg.dev/test-proj/fleet-scope/fleet-scope:.*,_PLATFORM=linux/amd64$' "$LOG_FILE" ||
  fail "build --cloud-build did not invoke expected gcloud builds submit"
if grep -q '^docker ' "$LOG_FILE"; then
  fail "build --cloud-build unexpectedly invoked docker"
fi

# 3. build rejects unknown flags.
reset_logs
if run_console build --bogus >/dev/null 2>&1; then
  fail "build --bogus should have failed"
fi

# 4. deploy --keep-secrets --dev TAG and deploy --dev --keep-secrets TAG both work without CRED_DIR.
for order in "--keep-secrets --dev" "--dev --keep-secrets"; do
  reset_logs
  # shellcheck disable=SC2086
  run_console deploy $order abc1234 >/dev/null
  grep -q '^kubectl --context kube-agents-hub -n fleet-scope get secret fleet-scope-slack$' "$LOG_FILE" ||
    fail "deploy ($order) did not check fleet-scope-slack"
  grep -q '^kubectl --context kube-agents-hub -n fleet-scope get secret fleet-scope-github$' "$LOG_FILE" ||
    fail "deploy ($order) did not check fleet-scope-github"
  if grep -q 'create secret' "$LOG_FILE"; then
    fail "deploy ($order) unexpectedly created secrets"
  fi
  grep -q 'image: us-central1-docker.pkg.dev/kcna-2026-demos/fleet-scope/fleet-scope:abc1234' "$APPLIED_FILE" ||
    fail "deploy ($order) did not substitute image tag"
  grep -q -- '- --dev-identity=dev@port-forward.local' "$APPLIED_FILE" ||
    fail "deploy ($order) did not inject --dev-identity"
  grep -q '^kubectl --context kube-agents-hub -n fleet-scope rollout restart deploy/fleet-scope$' "$LOG_FILE" ||
    fail "deploy ($order) did not restart rollout"
done

# 5. deploy --keep-secrets fails loudly when fleet-scope-slack is missing.
reset_logs
if TEST_MISSING_SLACK=true run_console deploy --keep-secrets abc1234 >/dev/null 2>"$TMP_ROOT/err"; then
  fail "deploy --keep-secrets should fail when fleet-scope-slack is missing"
fi
grep -q 'secret/fleet-scope-slack not found' "$TMP_ROOT/err" ||
  fail "missing slack secret did not print expected error"
if grep -q 'rollout restart' "$LOG_FILE"; then
  fail "deploy --keep-secrets restarted rollout despite missing slack secret"
fi

# 6. deploy --keep-secrets warns when fleet-scope-github is absent, but still deploys.
reset_logs
TEST_MISSING_GITHUB=true run_console deploy --keep-secrets abc1234 >/dev/null 2>"$TMP_ROOT/err"
grep -q 'warning: secret/fleet-scope-github not found' "$TMP_ROOT/err" ||
  fail "missing github secret did not emit warning"
grep -q '^kubectl --context kube-agents-hub -n fleet-scope rollout status deploy/fleet-scope' "$LOG_FILE" ||
  fail "deploy --keep-secrets did not complete rollout when only github secret was absent"

# 7. deploy without --keep-secrets still requires CRED_DIR/slack-bot-token.
reset_logs
if run_console deploy abc1234 >/dev/null 2>"$TMP_ROOT/err"; then
  fail "deploy without --keep-secrets should fail when CRED_DIR is missing"
fi
grep -q 'missing .*slack-bot-token' "$TMP_ROOT/err" ||
  fail "deploy without --keep-secrets did not report missing slack-bot-token"

# 8. deploy rejects unknown flags and duplicate TAG arguments.
if run_console deploy --bogus >/dev/null 2>&1; then
  fail "deploy --bogus should have failed"
fi
if run_console deploy tag1 tag2 >/dev/null 2>&1; then
  fail "deploy tag1 tag2 should have failed"
fi

# 9. Usage output includes both new flags and exits 2.
set +e
usage_out="$(run_console 2>&1)"
usage_rc=$?
set -e
[[ "$usage_rc" -eq 2 ]] || fail "usage exited $usage_rc, want 2"
grep -q -- '--cloud-build' <<<"$usage_out" || fail "usage missing --cloud-build"
grep -q -- '--keep-secrets' <<<"$usage_out" || fail "usage missing --keep-secrets"

echo "PASS: scripts/console_test.sh"
