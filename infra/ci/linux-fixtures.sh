#!/usr/bin/env bash
set -euo pipefail
[[ -d /opt/leafhour-ci/fixture-source-template ]]
fixture_root="$HOME/fixture-source"
mkdir -p "$fixture_root"
cp -a /opt/leafhour-ci/fixture-source-template/. "$fixture_root/"
cd "$fixture_root"
npm ci --no-audit --no-fund
npm run build:reader-runtime
# These are the repository workflow's real reader and PDF contracts and exact
# digest/arguments. They make no model requests and receive no production data.
docker run --rm --network none --platform linux/amd64 \
  --read-only --tmpfs /tmp:rw,exec,nosuid,size=256m \
  --entrypoint /var/lang/bin/node \
  --mount "type=bind,source=$PWD,target=/workspace,readonly" \
  public.ecr.aws/lambda/nodejs:24@sha256:9a096eb2cb6fa96419b5742e1b4a64b6bf7d3aa954beb92461a2a3e072061497 \
  /workspace/tools/check-reader-runtime.mjs /workspace/.reader-runtime
docker run --rm --network none --platform linux/amd64 \
  --read-only --tmpfs /tmp:rw,exec,nosuid,size=256m \
  --entrypoint /var/lang/bin/node \
  --mount "type=bind,source=$PWD,target=/workspace,readonly" \
  public.ecr.aws/lambda/nodejs:24@sha256:9a096eb2cb6fa96419b5742e1b4a64b6bf7d3aa954beb92461a2a3e072061497 \
  /workspace/tools/check-pdf-package.mjs /workspace
echo 'Repository reader and PDF Lambda fixtures passed.'
