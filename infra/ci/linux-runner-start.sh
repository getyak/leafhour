#!/usr/bin/env bash
set -euo pipefail
set +x
umask 077
cd /var/lib/leafhour-ci/job/runner
if [[ ${LEAFHOUR_CI_VERIFY_ONLY:-0} == 1 ]]; then
  unset ACTIONS_RUNNER_INPUT_TOKEN
  exec /opt/leafhour-ci/bin/linux-verify.sh
fi
: "${ACTIONS_RUNNER_INPUT_TOKEN:?registration token missing}"
: "${LEAFHOUR_RUNNER_NAME:?runner name missing}"
./config.sh --unattended --ephemeral --disableupdate \
  --url https://github.com/getyak/leafhour \
  --name "$LEAFHOUR_RUNNER_NAME" --labels leafhour-ci-linux --work _work
unset ACTIONS_RUNNER_INPUT_TOKEN
exec ./run.sh
