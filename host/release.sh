#!/bin/sh
# runs in nixstead-nix: release.sh <version> <break> <urgent> [kernel]  -> signed release in /s/pub/channel
set -e; export NIX_CONFIG="experimental-features = nix-command flakes"
M=$(nix build --no-link --print-out-paths "github:NixOS/nixpkgs/nixos-26.11#minisign^out" | head -1)/bin/minisign   # same version as on the servers
v=$1 b=$2 u=$3 k=${4:-latest}; mkdir -p /s/pub/channel "/s/rel/$v"; tar -C /s/src --exclude=.git -cf - . | tar -C "/s/rel/$v" -xf -
printf '{ version = "%s"; break = "%s"; kernel = "%s"; }\n' "$v" "$b" "$k" > "/s/rel/$v/os/release.nix"
src=$(nix store add --name source /s/rel/$v)
sys=$(nix build --no-link --print-out-paths "path:$src#nixosConfigurations.server.config.system.build.toplevel" 2>/s/run/rel$v.log) || { tail -5 /s/run/rel$v.log; exit 1; }
# No release without its checks. The test starts a container, which Nix allows only with these settings.
NIX_REMOTE=local NIX_CONFIG="experimental-features = nix-command flakes auto-allocate-uids cgroups
auto-allocate-uids = true
use-cgroups = true
system-features = nixos-test uid-range benchmark big-parallel" nix build --no-link "path:$src#checks.x86_64-linux.behaviour" "path:$src#checks.x86_64-linux.scripts" 2>>/s/run/rel$v.log || { tail -15 /s/run/rel$v.log; echo "checks failed: not released"; exit 1; }
ln -sfn $sys /nix/var/nix/gcroots/rel$v; ln -sfn $src /nix/var/nix/gcroots/src$v
nix copy --to "file:///s/pub/channel?compression=zstd&parallel-compression=true&secret-key=/s/run/cache.sec" $sys $src 2>&1 | grep -vE "copying|^$" | tail -3 || true
printf '{"version":%s,"source":"%s","urgent":%s}\n' "$v" "$src" "$u" > /s/rel/$v.json
[ -f /s/run/minisign.key ] || $M -G -W -p /s/run/minisign.pub -s /s/run/minisign.key >/dev/null 2>&1
tail -1 /s/run/minisign.pub > /s/pub/release.pub
$M -S -s /s/run/minisign.key -m /s/rel/$v.json -x /s/rel/$v.json.minisig >/dev/null 2>&1; $M -Vqm /s/rel/$v.json -P "$(cat /s/pub/release.pub)" -x /s/rel/$v.json.minisig; echo "release $v $sys"; du -sh /s/pub/channel
