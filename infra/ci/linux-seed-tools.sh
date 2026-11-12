#!/usr/bin/env bash
set -euo pipefail
[[ $(id -u) == 0 ]]
cache=/opt/leafhour-ci/toolcache-template
install -d -m 0755 "$cache/Python/3.12.16/x64" "$cache/node/22.23.3/x64"
if [[ ! -f "$cache/Python/3.12.16/x64.complete" ]]; then
  archive=/var/lib/leafhour-ci-root/python.tar.gz
  curl --fail --location --retry 3 --connect-timeout 15 --max-time 180 \
    https://github.com/actions/python-versions/releases/download/3.12.16-40260402378/python-3.12.16-linux-24.04-x64.tar.gz \
    -o "$archive"
  printf '%s  %s\n' dec61ed20cd3e71143f1642ef9966945dea8ae4f3e96b306205a710da4f2191a "$archive" | sha256sum --check --status
  tar -xzf "$archive" -C "$cache/Python/3.12.16/x64"
  rm -f "$archive" "$cache/Python/3.12.16/x64/setup.sh"
  touch "$cache/Python/3.12.16/x64.complete"
fi
ln -sfn ./bin/python3.12 "$cache/Python/3.12.16/x64/python"
ln -sfn python3.12 "$cache/Python/3.12.16/x64/bin/python"
ln -sfn python3.12 "$cache/Python/3.12.16/x64/bin/python312"
if [[ ! -f "$cache/node/22.23.3/x64.complete" ]]; then
  cp -a /opt/leafhour-ci/node/. "$cache/node/22.23.3/x64/"
  touch "$cache/node/22.23.3/x64.complete"
fi
chown -R root:root "$cache"
chmod -R go-w "$cache"
LD_LIBRARY_PATH="$cache/Python/3.12.16/x64/lib" \
  "$cache/Python/3.12.16/x64/bin/python" -c 'import ssl,sqlite3,ctypes,lzma,bz2,venv; print("Seeded Python 3.12 cache imports passed.")'
