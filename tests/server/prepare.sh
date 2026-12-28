#!/bin/bash
# On the fresh rented server, as root: container for building, swap, keys and the test's own settings
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive; s=/nixstead-build; mkdir -p $s/run $s/pub $s/rel
[ -e /swap-build ] || { fallocate -l 8G /swap-build; chmod 600 /swap-build; mkswap -q /swap-build; swapon /swap-build; }
apt-get update -qq; apt-get install -y -qq podman zstd >/dev/null
podman run -d --replace --name nixstead-nix -v nixstead-store:/nix -v $s:/s docker.io/nixos/nix:latest sleep infinity >/dev/null
[ -f $s/run/cache.sec ] || podman exec nixstead-nix sh -c 'umask 077; nix-store --generate-binary-cache-key nixstead-test-1 /s/run/cache.sec /s/run/cache.pub'
key=$(grep -m1 '^ssh-' /root/.ssh/authorized_keys)
sed -i -e "s|@KEY@|$key|" -e "s|@CACHEKEY@|$(cat $s/run/cache.pub)|" -e 's|http://10.0.2.2:8099/channel|http://127.0.0.1:8099/channel|' \
  -e 's|rest:http://10.0.2.2:8098/spike|/persist/bench/backup|' -e 's|^name = .*|name = "nixstead-test"|' $s/src/os/server.toml
cp $s/src/bench.nix $s/src/os/bench.nix; sed -i 's|\./care\.nix \]|./care.nix ./bench.nix ]|' $s/src/os/flake.nix; grep -c 'bench.nix' $s/src/os/flake.nix
! grep -n '@[A-Z]*@' $s/src/os/server.toml; podman exec nixstead-nix nix --version; free -g | tail -1
