#!/usr/bin/env bash
set -euo pipefail
[[ $(id -u) == 0 ]]
if [[ ! -e /run/netns/leafhour-ci ]]; then
  /usr/sbin/ip netns add leafhour-ci
fi
/usr/sbin/ip -n leafhour-ci link set lo up
