#!/usr/bin/env bash
set -euo pipefail
set +x
# Run on the authorized Mac, where gh already authenticates. The VPS receives
# only the repository registration token (one-hour TTL), never the gh credential.
# --watch maintains one slot, re-registering only after the previous service has
# fully stopped. Each registration and work directory still serves one job.
repo=${LEAFHOUR_CI_REPO:-getyak/leafhour}
[[ $repo == getyak/leafhour ]] || { echo 'Unexpected repository.' >&2; exit 1; }
mode=${1:---once}
[[ $mode == --once || $mode == --watch ]] || { echo 'Use --once or --watch.' >&2; exit 1; }
arm_once() {
  local state stale
  state=$(ssh -o BatchMode=yes macbook 'ssh -o BatchMode=yes smile-vps systemctl show -p ActiveState --value leafhour-ci.service') || return 1
  case "$state" in
    active|activating|deactivating|reloading) return 0 ;;
    inactive|failed) ;;
    *) echo 'Unexpected Linux service state; not arming.' >&2; return 1 ;;
  esac
  stale=$(gh api "repos/$repo/actions/runners" --jq '.runners[] | select(.name | startswith("leafhour-linux-")) | select(.status == "offline" and .busy == false) | .id') || return 1
  if [[ -n $stale ]]; then
    while IFS= read -r runner_id; do
      [[ $runner_id =~ ^[0-9]+$ ]] || return 1
      gh api --method DELETE "repos/$repo/actions/runners/$runner_id" || return 1
    done <<< "$stale"
  fi
  gh api --method POST "repos/$repo/actions/runners/registration-token" --jq .token |
    ssh -o BatchMode=yes macbook 'ssh -o BatchMode=yes smile-vps /opt/leafhour-ci/bin/linux-arm.sh'
}
if [[ $mode == --once ]]; then
  arm_once
  exit
fi
while true; do
  if ! arm_once; then
    printf '%s\n' 'Linux CI controller could not arm; will retry without changing any running service.' >&2
  fi
  sleep 30
done
