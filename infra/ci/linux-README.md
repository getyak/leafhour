# Isolated Linux CI

The Linux slot runs one GitHub Actions job at a time as `leafhour-ci`, without
sudo, host capabilities, production files, a Docker socket, or a reusable GitHub
administration credential. It is intended for the existing JavaScript, Python,
Go/actionlint, native PostgreSQL, and Lambda fixture checks in `ci.yml`.

`linux-runner.service` provides a private PID namespace and a read-only root
directory containing only the OS tools, public CA certificates, and CI tools.
Production `/etc`, `/opt`, `/var/lib`, other users' homes and host processes are
absent from that view. The CI UID is also denied traversal of `/opt/leafhour` by
host ACL. A dedicated network namespace has its own loopback for local HTTP and
database tests. Private/link-local/tailnet addresses and the host's own addresses
are denied for the whole worker cgroup. Public DNS is configured only inside the
CI rootfs; host DNS, forwarding and firewall rules are unchanged.

The network bootstrap creates only the named CI namespace and opens/configures
its TAP descriptor. Before forwarding packets it returns to the outer network,
drops to the separate `leafhour-ci-net` UID with no supplementary groups or
capabilities, clears its environment, and executes slirp4netns with seccomp and
host-loopback/DNS forwarding disabled. The forwarder has the same restricted
root filesystem view, its own PID namespace, a 128 MiB limit and 0.5 CPU quota.
The worker never sees the host's actual loopback or the helper's TAP descriptor.

The job has a 12 GiB ext4 work disk mounted `nodev,nosuid`, a 2 CPU quota,
2,500 MiB memory high watermark, 3 GiB memory limit, no swap, and 768 tasks.
Temporary directories use bounded tmpfs within that memory limit. The service
is not enabled to start unattended at boot. The dedicated work disk is mounted
at boot so explicitly armed runners can use it.

`docker` is a PATH-local shim for rootless Podman. The job has an empty capability
set and `NoNewPrivileges=yes`. Its rootfs deliberately exposes no subuid/subgid
ranges; VFS `ignore_chown_errors` folds image ownership into the CI UID. This is
suited to the pinned single-user Lambda Node fixture. It does not claim to
preserve multi-user image ownership semantics, provide Docker service-container
support, or test privileged containers. No global `docker` command is replaced.

PostgreSQL binaries create only temporary test databases. Installation disables
automatic system cluster creation and the new PostgreSQL service; it does not
restart any existing production service. Installed package versions are pinned
during future provisioning, so incompatible dependencies fail rather than
silently upgrading the shared host.

The runner release is checksum-pinned to official `actions/runner` 2.338.2.
Python 3.12.16 is checksum-pinned to the official `actions/python-versions`
Ubuntu 24.04 artifact and seeded into a fresh per-job tool cache. Node 22.23.3
is copied from the already checksum-verified, root-owned host installation.

## Provisioning and verification

Copy only the `linux-*` files to a root-only staging directory on the designated
Debian 13 x86_64 CI host and run `bash linux-install.sh` from that directory.
Existing PostgreSQL cluster policy is checked before installing packages.
The installer does not alter DNS, public ports, production source/releases,
production data, or any production service unit.

Run `/opt/leafhour-ci/bin/linux-arm.sh --verify` on the CI host. This checks the
filesystem boundary, immutable tools, Python 3.12 imports, a real native
PostgreSQL `initdb`/query/shutdown, rootless Podman, and the pinned Lambda image's
network/read-only/tmpfs behavior. Verification uses the same service boundary
and cleanup path as a real job.

For the repository's real Lambda fixtures, first stream `git archive HEAD` (or
the required source paths, with their original contents) into the root-owned
`/opt/leafhour-ci/fixture-source-template` directory. Run
`/opt/leafhour-ci/bin/linux-arm.sh --verify-fixtures`. It installs the repository
lockfile, builds the traced reader runtime, and executes both original workflow
commands, `check-reader-runtime.mjs` and `check-pdf-package.mjs`, against the exact
workflow image digest and container arguments. This is a capability preflight;
the original GitHub CI jobs and gate still have to pass for the final commit.
Remove the source template after recording the result if it is no longer needed.

## One-job registration

On the authorized Mac, run `bash infra/ci/linux-rearm.sh --once` to maintain one
online slot, or `bash infra/ci/linux-rearm.sh --watch` to rearm after every job.
The controller uses the existing local `gh` login and established SSH hops.
Only a repository registration token with a one-hour TTL crosses SSH stdin.
The GitHub administration credential and SSH private keys remain on the Mac.

The root controller stages a fresh home, workspace, tool cache and runner, then
registers `--ephemeral --disableupdate` with label `leafhour-ci-linux`. The token
is supplied through `ACTIONS_RUNNER_INPUT_TOKEN`, removed from disk immediately
after service start, and unset before the listener executes. The registration
serves one job. The listener's ordinary ephemeral credentials are removed with
the entire job tree when the service stops; all job processes are killed first.
Only root-owned diagnostic archives remain under `/var/lib/leafhour-ci/evidence`.
The Mac controller removes offline registrations belonging to this Linux pool
before arming another slot. Upstream workflow permissions and protected
environments must continue to withhold production/Apple secrets from these jobs.

Inspect only bounded, non-secret status with `systemctl show leafhour-ci.service`
and `gh api repos/getyak/leafhour/actions/runners`. Raw runner diagnostics and
apt/host comparison evidence stay in private root-only storage. Do not publish
registration tokens, runner credential files, private source archives or secrets.

## Stop and rollback

Stop the Mac controller first, then stop `leafhour-ci.service`. Wait until the
unit is inactive and its job tree has been removed. Remove the matching runner
registration through the authorized Mac's GitHub API if it remains offline.
Do not remove a busy registration. The CI mount, work disk, rootfs and tools can
then be archived or removed independently of all production paths. Do not
uninstall shared OS packages or restart existing services as a CI rollback.
