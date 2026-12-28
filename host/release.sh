#!/bin/bash
# runs in senorvps-nix: release.sh <version> <break> <urgent> [kernel] [tuned_gcc]  -> signed release in $STATE_DIR/pub/channel
set -euo pipefail
export NIX_CONFIG="experimental-features = nix-command flakes"
v=$1 b=$2 u=$3 k=${4:-latest} tg=${5:-false}
STATE_DIR=${STATE_DIR:-/s}
SRC_DIR=${SRC_DIR:-$STATE_DIR/src}
if ! [[ "$v" =~ ^[1-9][0-9]*$ ]]; then
  echo "invalid version: $v" >&2
  exit 1
fi
case "$b" in
  ""|ssh|boot) ;;
  *) echo "invalid break mode: $b" >&2; exit 1 ;;
esac
[[ "$u" == true || "$u" == false ]] || { echo "invalid urgent flag: $u" >&2; exit 1; }
[[ "$tg" == true || "$tg" == false ]] || { echo "invalid tuned_gcc flag: $tg" >&2; exit 1; }
[[ "$k" == latest || "$k" =~ ^[0-9]+_[0-9]+$ ]] || { echo "invalid kernel: $k" >&2; exit 1; }
SYSTEM=${SYSTEM:-}
if [ -z "$SYSTEM" ]; then
  arch=$(uname -m)
  case "$arch" in
    x86_64 | aarch64) SYSTEM="$arch-linux" ;;
    *) echo "unsupported architecture: $arch" >&2; exit 1 ;;
  esac
fi
case "$SYSTEM" in
  x86_64-linux) config_name=server ;;
  aarch64-linux) config_name=server-aarch64 ;;
  *) echo "unsupported system: $SYSTEM" >&2; exit 1 ;;
esac
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S warning "$SRC_DIR"/host/*.sh
fi
# Building SYSTEM=aarch64-linux needs a native aarch64-linux builder (or binfmt emulation), because replaceDependencies evaluates a derivation for the target system.
mkdir -p "$STATE_DIR/run" "$STATE_DIR/pub/channel"
rev=$(nix eval --raw --impure --expr "(builtins.fromJSON (builtins.readFile \"$SRC_DIR/flake.lock\")).nodes.nixpkgs.locked.rev")
[ -n "$rev" ] && [ "$rev" != null ] || { echo "no nixpkgs rev in $SRC_DIR/flake.lock" >&2; exit 1; }
M=$(nix build --no-link --print-out-paths "github:NixOS/nixpkgs/${rev}#minisign^out" | head -1)/bin/minisign   # same version as on the servers
stage="$STATE_DIR/rel/$v"
rm -rf -- "$stage"
mkdir -p "$stage/host"
tar -C "$SRC_DIR" -cf - flake.nix flake.lock server.toml os | tar -C "$stage" -xf -
cp "$SRC_DIR/host/restore.sh" "$stage/host/restore.sh"
printf '{\n  version = "%s";\n  break = "%s";\n  kernel = "%s";\n  tuned_gcc = %s;\n}\n' "$v" "$b" "$k" "$tg" > "$stage/os/release.nix"
src=$(nix store add --name source "$stage")
sys=$(nix build --no-link --print-out-paths "path:$src#nixosConfigurations.$config_name.config.system.build.toplevel" 2>"$STATE_DIR/run/rel$v.log") || { tail -5 "$STATE_DIR/run/rel$v.log"; exit 1; }
# No release without its checks. The test starts a container, which Nix allows only with these settings.
check_config="experimental-features = nix-command flakes auto-allocate-uids cgroups
auto-allocate-uids = true
use-cgroups = true
system-features = nixos-test uid-range benchmark big-parallel"
checks=("path:$src#checks.$SYSTEM."{formatting,bad-config,minimal-config,updates-channel-key-guard,behaviour,scripts})
if [ "$(id -u)" -eq 0 ]; then
  NIX_REMOTE=local NIX_CONFIG="$check_config" nix build --no-link "${checks[@]}" 2>>"$STATE_DIR/run/rel$v.log" || { tail -15 "$STATE_DIR/run/rel$v.log"; echo "checks failed: not released"; exit 1; }
  ln -sfn "$sys" "/nix/var/nix/gcroots/rel$v"
  ln -sfn "$src" "/nix/var/nix/gcroots/src$v"
else
  NIX_CONFIG="$check_config" nix build --no-link "${checks[@]}" 2>>"$STATE_DIR/run/rel$v.log" || { tail -15 "$STATE_DIR/run/rel$v.log"; echo "checks failed: not released"; exit 1; }
  mkdir -p "$STATE_DIR/run/gcroots"
  nix-store --add-root "$STATE_DIR/run/gcroots/rel$v" --indirect --realise "$sys" >/dev/null
  nix-store --add-root "$STATE_DIR/run/gcroots/src$v" --indirect --realise "$src" >/dev/null
fi
if ! nix copy --to "file://$STATE_DIR/pub/channel?compression=zstd&compression-level=6&parallel-compression=true&want-mass-query=true&priority=30&secret-key=$STATE_DIR/run/cache.sec" "$sys" "$src" > "$STATE_DIR/run/copy$v.log" 2>&1; then
  tail -10 "$STATE_DIR/run/copy$v.log"
  echo "nix copy failed: not released"
  exit 1
fi
grep -vE "copying|^$" "$STATE_DIR/run/copy$v.log" | tail -3 || true
printf '{"version":%s,"source":"%s","urgent":%s}\n' "$v" "$src" "$u" > "$STATE_DIR/rel/$v.json"
[ -f "$STATE_DIR/run/minisign.key" ] || "$M" -G -W -p "$STATE_DIR/run/minisign.pub" -s "$STATE_DIR/run/minisign.key" >/dev/null 2>&1
tail -1 "$STATE_DIR/run/minisign.pub" > "$STATE_DIR/pub/release.pub"
"$M" -S -s "$STATE_DIR/run/minisign.key" -m "$STATE_DIR/rel/$v.json" -x "$STATE_DIR/rel/$v.json.minisig" >/dev/null 2>&1
"$M" -Vqm "$STATE_DIR/rel/$v.json" -P "$(cat "$STATE_DIR/pub/release.pub")" -x "$STATE_DIR/rel/$v.json.minisig"
echo "release $v $sys"
du -sh "$STATE_DIR/pub/channel"
