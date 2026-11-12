#!/usr/bin/env bash
set -euo pipefail
set +x
umask 077
[[ $(id -u) == 0 ]] || { echo 'Run as root.' >&2; exit 1; }
exec 9>/run/leafhour-ci-arm.lock
flock -n 9 || { echo 'Another controller is preparing this runner.' >&2; exit 1; }
state=$(systemctl show -p ActiveState --value leafhour-ci.service)
if [[ $state != inactive && $state != failed ]]; then
  echo 'A Linux CI runner is already active; refusing to overlap.' >&2
  exit 1
fi
trap 'rm -f /run/leafhour-ci-registration.env' EXIT
mountpoint -q /var/lib/leafhour-ci
[[ $(findmnt -n -o SOURCE /var/lib/leafhour-ci) == /dev/loop* ]]
[[ -d /var/lib/leafhour-ci/job ]] && find /var/lib/leafhour-ci/job -xdev -depth -delete
install -d -o leafhour-ci -g leafhour-ci -m 0700 \
  /var/lib/leafhour-ci/job/runner /var/lib/leafhour-ci/job/home \
  /var/lib/leafhour-ci/job/runtime /var/lib/leafhour-ci/job/tmp \
  /var/lib/leafhour-ci/job/toolcache
cp -a /opt/leafhour-ci/runner-template/. /var/lib/leafhour-ci/job/runner/
if [[ -d /opt/leafhour-ci/toolcache-template ]]; then
  cp -a /opt/leafhour-ci/toolcache-template/. /var/lib/leafhour-ci/job/toolcache/
fi
chown -R leafhour-ci:leafhour-ci /var/lib/leafhour-ci/job
if [[ ${1:-} == --verify || ${1:-} == --verify-fixtures ]]; then
  printf 'LEAFHOUR_CI_VERIFY_ONLY=1\n' > /run/leafhour-ci-registration.env
  if [[ ${1:-} == --verify-fixtures ]]; then
    printf 'LEAFHOUR_CI_VERIFY_SOURCE=1\n' >> /run/leafhour-ci-registration.env
  fi
else
  IFS= read -r registration_token
  [[ $registration_token =~ ^[A-Za-z0-9_]+$ ]] || { echo 'Invalid registration token format.' >&2; exit 1; }
  name="leafhour-linux-$(date -u +%Y%m%dT%H%M%S)-$RANDOM"
  printf 'ACTIONS_RUNNER_INPUT_TOKEN=%s\nLEAFHOUR_RUNNER_NAME=%s\n' "$registration_token" "$name" > /run/leafhour-ci-registration.env
  unset registration_token
fi
chmod 0600 /run/leafhour-ci-registration.env
systemctl reset-failed leafhour-ci.service || true
systemctl start leafhour-ci.service
# systemd has already read EnvironmentFile. Do not leave a reusable token on disk.
rm -f /run/leafhour-ci-registration.env
printf '%s\n' 'Started one-job isolated Linux CI runner.'
