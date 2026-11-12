#!/usr/bin/env bash
set -euo pipefail
set +x
# This trusted root helper retains the configured root directory and bind view;
# the '+' prefix does not retain every worker sandbox setting. It operates only
# on the fixed CI paths below and does not execute code from the job workspace.
[[ $(id -u) == 0 ]] || exit 1
[[ -d /var/lib/leafhour-ci/job ]] || exit 0
cleanup_job() {
  trap - EXIT
  # Never follow an attacker-controlled symlink. Diagnostic failures, including
  # ENOSPC, must never skip removal of the job tree and its runner credentials.
  find /var/lib/leafhour-ci/job -xdev -depth -delete
  printf '%s\n' 'CI job worktree, home, tool cache, and runner credentials removed.'
}
trap cleanup_job EXIT
if ! mkdir -p /var/lib/leafhour-ci/evidence; then
  printf '%s\n' 'Runner diagnostics unavailable: evidence directory not writable.' >&2
  exit 0
fi
chmod 0700 /var/lib/leafhour-ci/evidence
if [[ ! -L /var/lib/leafhour-ci/job/runner && -d /var/lib/leafhour-ci/job/runner/_diag && ! -L /var/lib/leafhour-ci/job/runner/_diag ]]; then
  stamp=$(date -u +%Y%m%dT%H%M%S%N)
  archive="/var/lib/leafhour-ci/evidence/runner-$stamp.tgz"
  # Bound both compressed bytes and traversal/compression time. Incomplete
  # archives are removed, including when the job has filled its own work disk.
  if timeout --kill-after=1s 5s tar --one-file-system -C /var/lib/leafhour-ci/job/runner -czf - _diag |
    head -c 8388608 > "$archive"; then
    if [[ $(stat -c %s "$archive") -lt 8388608 ]]; then
      chmod 0600 "$archive"
    else
      rm -f "$archive"
      printf '%s\n' 'Runner diagnostics skipped: exceeded 8 MiB archive budget.' >&2
    fi
  else
    rm -f "$archive"
    printf '%s\n' 'Runner diagnostics unavailable: archive failed or exceeded its time/space budget.' >&2
  fi
fi
