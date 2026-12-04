#!/usr/bin/env bash
# Build the patched Online Boutique images (images/boutique-patched/): the
# upstream v0.10.7 adservice, currencyservice and paymentservice with Alpine's
# brotli upgraded past CVE-2026-111497. Each image is pushed only after it
# reports brotli >= 1.2.1-r0. The pushed digests are written to
# tools/patched_images.txt, which tools/patch_images.py applies to a fleet repo.
#
# Usage: [TAG=v0.10.7-brotliN] boutique-images.sh build [--cloud-build]
#          docker on this host by default; --cloud-build runs the same build on
#          Cloud Build in IMAGE_PROJECT, for hosts without docker
#
# A tag is built once: the script refuses a TAG that already exists, so a tag
# only ever names an image that passed the check. Bump TAG to rebuild.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
readonly BUILD_DIR="$SCRIPT_DIR/../images/boutique-patched"
readonly PINS_FILE="$SCRIPT_DIR/../tools/patched_images.txt"
# The same registry as the console image (scripts/console.sh): both workload
# clusters' nodes can pull from it.
readonly IMAGE_PROJECT="${IMAGE_PROJECT:-kcna-2026-demos}"
readonly REGISTRY_HOST="us-central1-docker.pkg.dev"
readonly IMAGE_REPO="$REGISTRY_HOST/$IMAGE_PROJECT/fleet-scope"
readonly TAG="${TAG:-v0.10.7-brotli1}"

die() {
  echo "error: $*" >&2
  exit 1
}

services() { grep -Ev '^\s*(#|$)' "$BUILD_DIR/bases.txt" | cut -d' ' -f1; }

# Write "<service> <repo>/<service>:<tag>@<digest>" for every pushed image.
write_pins() {
  local service digest tmp
  tmp="$(mktemp)"
  {
    echo "# Written by scripts/boutique-images.sh; applied by tools/patch_images.py."
    echo "# <service> <patched image, pinned by digest>"
  } >"$tmp"
  for service in $(services); do
    digest="$(gcloud artifacts docker images describe "$IMAGE_REPO/$service:$TAG" \
      --project "$IMAGE_PROJECT" --format='value(image_summary.digest)')"
    [[ "$digest" == sha256:* ]] || die "no digest for $IMAGE_REPO/$service:$TAG"
    echo "$service $IMAGE_REPO/$service:$TAG@$digest" >>"$tmp"
  done
  mv "$tmp" "$PINS_FILE"
  cat "$PINS_FILE"
}

case "${1:-}" in
  build)
    for service in $(services); do
      if gcloud artifacts docker images describe "$IMAGE_REPO/$service:$TAG" \
        --project "$IMAGE_PROJECT" >/dev/null 2>&1; then
        die "$IMAGE_REPO/$service:$TAG exists; set TAG to a new value to rebuild"
      fi
    done
    if [[ "${2:-}" == "--cloud-build" ]]; then
      gcloud builds submit "$BUILD_DIR" --project "$IMAGE_PROJECT" \
        --config "$BUILD_DIR/cloudbuild.yaml" --substitutions "_REPO=$IMAGE_REPO,_TAG=$TAG"
    else
      gcloud auth configure-docker "$REGISTRY_HOST" --quiet >/dev/null
      "$BUILD_DIR/build.sh" "$IMAGE_REPO" "$TAG"
    fi
    write_pins
    ;;
  *)
    sed -n '2,13p' "$0"
    exit 2
    ;;
esac
