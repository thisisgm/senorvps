#!/bin/bash
# runs in senorvps-nix: release.sh <version> <break> <urgent> [kernel] [tuned_gcc]  -> signed release in /s/pub/channel
set -euo pipefail
export NIX_CONFIG="experimental-features = nix-command flakes"
v=$1 b=$2 u=$3 k=${4:-latest} tg=${5:-false}
if ! [[ "$v" =~ ^[1-9][0-9]*$ ]]; then
  echo "invalid version: $v" >&2
  exit 1
fi
[[ "$u" == true || "$u" == false ]] || { echo "invalid urgent flag: $u" >&2; exit 1; }
[[ "$tg" == true || "$tg" == false ]] || { echo "invalid tuned_gcc flag: $tg" >&2; exit 1; }
[[ "$k" == latest || "$k" =~ ^[0-9]+_[0-9]+$ ]] || { echo "invalid kernel: $k" >&2; exit 1; }
rev=$(nix eval --raw --impure --expr '(builtins.fromJSON (builtins.readFile /s/src/flake.lock)).nodes.nixpkgs.locked.rev')
[ -n "$rev" ] && [ "$rev" != null ] || { echo "no nixpkgs rev in /s/src/flake.lock" >&2; exit 1; }
M=$(nix build --no-link --print-out-paths "github:NixOS/nixpkgs/${rev}#minisign^out" | head -1)/bin/minisign   # same version as on the servers
mkdir -p /s/pub/channel
rm -rf -- "/s/rel/$v"
mkdir -p "/s/rel/$v"
tar -C /s/src -cf - flake.nix flake.lock server.toml os | tar -C "/s/rel/$v" -xf -
printf '{\n  version = "%s";\n  break = "%s";\n  kernel = "%s";\n  tuned_gcc = %s;\n}\n' "$v" "$b" "$k" "$tg" > "/s/rel/$v/os/release.nix"
src=$(nix store add --name source "/s/rel/$v")
sys=$(nix build --no-link --print-out-paths "path:$src#nixosConfigurations.server.config.system.build.toplevel" 2>"/s/run/rel$v.log") || { tail -5 "/s/run/rel$v.log"; exit 1; }
# No release without its checks. The test starts a container, which Nix allows only with these settings.
NIX_REMOTE=local NIX_CONFIG="experimental-features = nix-command flakes auto-allocate-uids cgroups
auto-allocate-uids = true
use-cgroups = true
system-features = nixos-test uid-range benchmark big-parallel" nix build --no-link "path:$src#checks.x86_64-linux.formatting" "path:$src#checks.x86_64-linux.bad-config" "path:$src#checks.x86_64-linux.behaviour" "path:$src#checks.x86_64-linux.scripts" 2>>"/s/run/rel$v.log" || { tail -15 "/s/run/rel$v.log"; echo "checks failed: not released"; exit 1; }
ln -sfn "$sys" "/nix/var/nix/gcroots/rel$v"
ln -sfn "$src" "/nix/var/nix/gcroots/src$v"
if ! nix copy --to "file:///s/pub/channel?compression=zstd&compression-level=6&parallel-compression=true&want-mass-query=true&priority=30&secret-key=/s/run/cache.sec" "$sys" "$src" > "/s/run/copy$v.log" 2>&1; then
  tail -10 "/s/run/copy$v.log"
  echo "nix copy failed: not released"
  exit 1
fi
grep -vE "copying|^$" "/s/run/copy$v.log" | tail -3 || true
printf '{"version":%s,"source":"%s","urgent":%s}\n' "$v" "$src" "$u" > "/s/rel/$v.json"
[ -f /s/run/minisign.key ] || "$M" -G -W -p /s/run/minisign.pub -s /s/run/minisign.key >/dev/null 2>&1
tail -1 /s/run/minisign.pub > /s/pub/release.pub
"$M" -S -s /s/run/minisign.key -m "/s/rel/$v.json" -x "/s/rel/$v.json.minisig" >/dev/null 2>&1
"$M" -Vqm "/s/rel/$v.json" -P "$(cat /s/pub/release.pub)" -x "/s/rel/$v.json.minisig"
echo "release $v $sys"
du -sh /s/pub/channel
