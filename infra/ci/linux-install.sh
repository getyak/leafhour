#!/usr/bin/env bash
set -euo pipefail
set +x
umask 022
[[ $(id -u) == 0 ]] || { echo 'Run as root.' >&2; exit 1; }
[[ $(uname -m) == x86_64 ]]
source_dir=$(cd -- "$(dirname -- "$0")" && pwd)
installed_status=$(dpkg-query -W -f='${binary:Package}\t${db:Status-Status}\n')
postgres_was_installed=$(awk -F '\t' '$1=="postgresql-common" {print $2}' <<< "$installed_status")
unset installed_status
if command -v pg_lsclusters >/dev/null 2>&1; then
  existing_clusters=$(pg_lsclusters --no-header) || { echo 'PostgreSQL inventory failed; refusing to provision.' >&2; exit 1; }
  if [[ -n $existing_clusters ]]; then
    echo 'Existing PostgreSQL clusters must be preserved; refusing to provision.' >&2
    exit 1
  fi
fi
postgres_load_before=$(systemctl show -p LoadState --value postgresql.service) || { echo 'PostgreSQL unit inventory failed; refusing to provision.' >&2; exit 1; }
if [[ $postgres_load_before != not-found ]]; then
  [[ $postgres_load_before == loaded || $postgres_load_before == masked ]] || { echo 'PostgreSQL unit state is uncertain; refusing to provision.' >&2; exit 1; }
  if postgres_state=$(systemctl is-active postgresql.service); then
    postgres_state_status=0
  else
    postgres_state_status=$?
  fi
  case "$postgres_state_status:$postgres_state" in
    3:inactive|3:failed) ;;
    *) echo 'PostgreSQL service is active or its state is uncertain; refusing to provision.' >&2; exit 1 ;;
  esac
fi
install -d -m 0755 /etc/postgresql-common
# PostgreSQL is a test binary dependency, not a host service/database.
if [[ ! -f /etc/postgresql-common/createcluster.conf ]]; then
  printf 'create_main_cluster = false\n' > /etc/postgresql-common/createcluster.conf
elif ! grep -Eq '^create_main_cluster\s*=\s*false\s*$' /etc/postgresql-common/createcluster.conf; then
  echo 'Existing PostgreSQL cluster policy needs explicit inspection; stopping.' >&2
  exit 1
fi
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
install -d -m 0700 /var/lib/leafhour-ci-root/apt-preferences
# Preserve every installed package version. Missing compatible dependencies must
# fail the provision rather than silently upgrade a shared production host.
dpkg-query -W -f='${binary:Package}\t${Version}\t${db:Status-Status}\n' |
  awk -F '\t' '$3=="installed" {print "Package: " $1 "\nPin: version " $2 "\nPin-Priority: 1001\n"}' \
  > /var/lib/leafhour-ci-root/apt-preferences/installed
apt-get update
apt-get -o Dir::Etc::preferencesparts=/var/lib/leafhour-ci-root/apt-preferences \
  install -y --no-install-recommends --no-upgrade \
  podman uidmap slirp4netns fuse-overlayfs crun \
  git curl python3 python3-venv python3-pip golang-go \
  libpq-dev postgresql-17 postgresql-client-17 \
  libicu76 libssl3t64 zlib1g libkrb5-3 libunwind8 \
  acl ca-certificates unzip xz-utils e2fsprogs util-linux iproute2
installed_clusters=$(pg_lsclusters --no-header) || { echo 'PostgreSQL inventory failed after installation; no service changes made.' >&2; exit 1; }
[[ -z $installed_clusters ]] || { echo 'Unexpected PostgreSQL cluster; aborting provisioning without altering its service.' >&2; exit 1; }
if [[ $postgres_was_installed != installed && $postgres_load_before == not-found || -f /var/lib/leafhour-ci-root/postgresql-installed-by-ci ]]; then
  # The empty target was first introduced by this CI provision. An existing,
  # non-CI service is never stopped or disabled, even when it has no cluster.
  systemctl disable --now postgresql.service
  install -m 0600 /dev/null /var/lib/leafhour-ci-root/postgresql-installed-by-ci
fi
if ! id leafhour-ci >/dev/null 2>&1; then
  useradd --system --user-group --no-create-home --home-dir /var/lib/leafhour-ci/job/home --shell /usr/sbin/nologin leafhour-ci
  usermod --add-subuids 400000-465535 --add-subgids 400000-465535 leafhour-ci
fi
usermod --home /var/lib/leafhour-ci/job/home leafhour-ci
[[ $(id -Gn leafhour-ci) == leafhour-ci ]]
if ! id leafhour-ci-net >/dev/null 2>&1; then
  useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin leafhour-ci-net
fi
[[ $(getent passwd leafhour-ci | cut -d: -f7) == /usr/sbin/nologin ]]
sysctl kernel.unprivileged_userns_clone user.max_user_namespaces
[[ $(sysctl -n kernel.unprivileged_userns_clone) == 1 ]]
[[ $(sysctl -n user.max_user_namespaces) -gt 0 ]]
install -d -m 0755 /opt/leafhour-ci/bin /opt/leafhour-ci/runner-template
install -d -m 0700 /var/lib/leafhour-ci-root
install -d -m 0755 /var/lib/leafhour-ci-root/sandbox
for dir in usr etc opt var var/lib var/tmp run tmp root home dev proc sys; do
  install -d -m 0755 "/var/lib/leafhour-ci-root/sandbox/$dir"
done
install -o root -g root -m 0755 "$source_dir/linux-network-start.py" /opt/leafhour-ci/bin/linux-network-start.py
ln -sfn /run /var/lib/leafhour-ci-root/sandbox/var/run
for dir in bin sbin lib lib64; do
  ln -sfn "usr/$dir" "/var/lib/leafhour-ci-root/sandbox/$dir"
done
# Only the CI UID/GID is mapped inside this rootfs. No setuid mapping helper or
# host subuid ranges are available to a job. VFS folds image file ownership.
install -m 0644 /dev/null /var/lib/leafhour-ci-root/sandbox/etc/subuid
install -m 0644 /dev/null /var/lib/leafhour-ci-root/sandbox/etc/subgid
install -d -m 0755 /var/lib/leafhour-ci-root/sandbox/etc/containers
printf '{"default":[{"type":"insecureAcceptAnything"}]}\n' \
  > /var/lib/leafhour-ci-root/sandbox/etc/containers/policy.json
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\noptions timeout:2 attempts:2\n' \
  > /var/lib/leafhour-ci-root/sandbox/etc/resolv.conf
if [[ ! -e /var/lib/leafhour-ci-root/workdisk.ext4 ]]; then
  truncate -s 12G /var/lib/leafhour-ci-root/workdisk.ext4
  chmod 0600 /var/lib/leafhour-ci-root/workdisk.ext4
  mkfs.ext4 -q -m 0 -L leafhour-ci /var/lib/leafhour-ci-root/workdisk.ext4
fi
install -d -m 0755 /var/lib/leafhour-ci
cat > '/etc/systemd/system/var-lib-leafhour\x2dci.mount' <<'MOUNT'
[Unit]
Description=Bounded disposable Leafhour CI work disk
[Mount]
What=/var/lib/leafhour-ci-root/workdisk.ext4
Where=/var/lib/leafhour-ci
Type=ext4
Options=loop,nodev,nosuid,noatime
[Install]
WantedBy=multi-user.target
MOUNT
systemctl daemon-reload
systemctl enable --now 'var-lib-leafhour\x2dci.mount'
install -d -m 0700 /var/lib/leafhour-ci/evidence
if [[ ! -x /opt/leafhour-ci/runner-template/bin/Runner.Listener ]]; then
  runner_archive=/var/lib/leafhour-ci-root/actions-runner.tar.gz
  curl --fail --location --retry 3 --connect-timeout 15 --max-time 300 \
    https://github.com/actions/runner/releases/download/v2.338.2/actions-runner-linux-x64-2.338.2.tar.gz \
    -o "$runner_archive"
  printf '%s  %s\n' baebf204307bac6193480852732f0aba2ae97b6c5597c244f4d5558390147c40 "$runner_archive" | sha256sum --check --status
  tar -xzf "$runner_archive" -C /opt/leafhour-ci/runner-template
  rm -f "$runner_archive"
fi
if [[ ! -x /opt/leafhour-ci/node/bin/node ]]; then
  cp -a /opt/leafhour/runtime/node-v22.23.3-linux-x64 /opt/leafhour-ci/node
fi
printf '%s  %s\n' fde6a4bf8d0562f7751d1a2d6cb9b417c4cfe107bbcb0aa3e9a24e125e348f48 \
  /opt/leafhour-ci/node/bin/node | sha256sum --check --status
for script in linux-runner-start.sh linux-runner-cleanup.sh linux-arm.sh linux-verify.sh linux-seed-tools.sh linux-fixtures.sh linux-network-prepare.sh; do
  install -o root -g root -m 0755 "$source_dir/$script" "/opt/leafhour-ci/bin/$script"
done
/opt/leafhour-ci/bin/linux-seed-tools.sh
install -o root -g root -m 0755 "$source_dir/linux-docker" /opt/leafhour-ci/bin/docker
cat > /opt/leafhour-ci/containers.conf <<'CONF'
[engine]
cgroup_manager="cgroupfs"
events_logger="file"
runtime="crun"
CONF
cat > /opt/leafhour-ci/storage.conf <<'CONF'
[storage]
driver="vfs"
runroot="/var/lib/leafhour-ci/job/runtime/containers"
graphroot="/var/lib/leafhour-ci/job/home/containers"
[storage.options.vfs]
ignore_chown_errors="true"
CONF
install -o root -g root -m 0644 "$source_dir/linux-runner.service" /etc/systemd/system/leafhour-ci.service
install -o root -g root -m 0644 "$source_dir/linux-network.service" /etc/systemd/system/leafhour-ci-network.service
install -o root -g root -m 0644 "$source_dir/linux-network-prepare.service" /etc/systemd/system/leafhour-ci-network-prepare.service
install -d -m 0755 /etc/systemd/system/leafhour-ci.service.d
{
  printf '[Service]\n'
  ip -o addr show scope global | awk '$3=="inet" || $3=="inet6" {sub(/\/.*/, "", $4); print "IPAddressDeny=" $4}'
  host_address=$(ip -o -4 route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++)if($i=="src"){print $(i+1);exit}}')
  printf 'Environment=LEAFHOUR_CI_HOST_ADDRESS=%s\n' "$host_address"
} > /etc/systemd/system/leafhour-ci.service.d/host-addresses.conf
# DAC also denies this user access outside the service's restricted root view.
setfacl -m u:leafhour-ci:---,u:leafhour-ci-net:--- /opt/leafhour
systemctl daemon-reload
systemctl enable --now leafhour-ci-network.service
systemd-analyze verify /etc/systemd/system/leafhour-ci.service
pg_lsclusters
systemctl is-active leafhour-hosted.service leafhour-web.service leafhour-tunnel.service
printf '%s\n' 'Installed bounded Linux CI. Runner remains stopped until explicitly armed.'
