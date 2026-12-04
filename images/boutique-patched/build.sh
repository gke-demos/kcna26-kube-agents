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

# Build each image in bases.txt from its pinned upstream digest, check the
# result, and only then push it. Runs on a workstation or as the Cloud Build
# step (cloudbuild.yaml); scripts/boutique-images.sh is the entry point.
#
# An image is pushed only if every installed brotli package is at or above
# MIN_BROTLI and it runs as the upstream image's user (root when upstream sets
# none, which is what an unset USER means).
#
# Usage: build.sh <target-repo> <tag>
#   e.g. build.sh us-central1-docker.pkg.dev/kcna-2026-demos/fleet-scope v0.10.7-brotli1
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly HERE
readonly UPSTREAM_REPO="us-central1-docker.pkg.dev/online-boutique-ci/microservices-demo"
readonly MIN_BROTLI="1.2.1-r0"
readonly PLATFORM="linux/amd64"
readonly DEFAULT_USER="root"
# Prints "<package> <version>" for every installed package named *brotli*.
readonly LIST_BROTLI='awk -F: '\''$1=="P"{p=$2} $1=="V"&&p~/brotli/{print p, $2}'\'' /lib/apk/db/installed'

repo="${1:?usage: build.sh <target-repo> <tag>}"
tag="${2:?usage: build.sh <target-repo> <tag>}"

die() {
  echo "error: $*" >&2
  exit 1
}

# </dev/null: these run inside `while read` loops and must not eat their input.
in_image() { docker run --rm --platform "$PLATFORM" --user 0 --entrypoint sh "$1" -c "$2" </dev/null; }

# Fail unless every brotli package in image $1 is >= MIN_BROTLI.
check_brotli() {
  local image="$1" packages package version order
  packages="$(in_image "$image" "$LIST_BROTLI")"
  [[ -n "$packages" ]] || die "$image: no brotli package installed; is it still an Alpine image with brotli?"
  while read -r package version; do
    order="$(in_image "$image" "apk version -t '$version' '$MIN_BROTLI'")"
    [[ "$order" == "=" || "$order" == ">" ]] ||
      die "$image: $package $version is below $MIN_BROTLI (apk version -t says '$order')"
    echo "$image: $package $version (>= $MIN_BROTLI)"
  done <<<"$packages"
}

while read -r service digest <&3; do
  base="$UPSTREAM_REPO/$service@$digest"
  image="$repo/$service:$tag"
  docker pull --quiet --platform "$PLATFORM" "$base" >/dev/null
  echo "$base: $(in_image "$base" "$LIST_BROTLI" | paste -sd, -) before"
  base_user="$(docker inspect --format '{{.Config.User}}' "$base")"
  docker build --platform "$PLATFORM" --build-arg "BASE=$base" \
    --build-arg "RUN_USER=${base_user:-$DEFAULT_USER}" -t "$image" "$HERE"
  check_brotli "$image"
  user="$(docker inspect --format '{{.Config.User}}' "$image")"
  [[ "$user" == "${base_user:-$DEFAULT_USER}" ]] ||
    die "$image: USER is '$user', upstream's is '${base_user:-$DEFAULT_USER}'"
  docker push --quiet "$image"
done 3< <(grep -Ev '^\s*(#|$)' "$HERE/bases.txt")
