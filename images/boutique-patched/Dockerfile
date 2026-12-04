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

# An upstream Online Boutique image with Alpine's brotli upgraded past
# CVE-2026-111497 (fixed in 1.2.1-r0) and nothing else changed. build.sh passes
# BASE (the upstream image, pinned by digest) and RUN_USER (the upstream
# image's USER, so the override does not change who the container runs as).
# Remove once upstream ships a fixed release:
# https://github.com/GoogleCloudPlatform/microservices-demo/issues/3613
ARG BASE
FROM ${BASE}
ARG RUN_USER=root
USER root
# Every installed brotli package: the set build.sh checks.
RUN apk info | grep brotli | xargs -r apk upgrade --no-cache
USER ${RUN_USER}
