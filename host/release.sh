#!/bin/bash
# runs in senorvps-nix: release.sh <version> <break> <urgent> [kernel] [tuned_gcc]  -> signed release in $STATE_DIR/pub/channel
set -euo pipefail
export NIX_CONFIG="experimental-features = nix-command flakes"
v=$1 b=$2 u=$3 k=${4:-latest} tg=${5:-false}
STATE_DIR=${STATE_DIR:-/s}
SRC_DIR=${SRC_DIR:-$STATE_DIR/src}
RELEASE_PHASE=${RELEASE_PHASE:-all}
SIGN_MANIFEST=${SIGN_MANIFEST:-1}
EXPECTED_CACHE_PUB_FILE=${EXPECTED_CACHE_PUB_FILE:-}
EXPECTED_RELEASE_PUB_FILE=${EXPECTED_RELEASE_PUB_FILE:-}
DELTA_CACHE=${DELTA_CACHE:-0}
SKIP_CHECKS=${SKIP_CHECKS:-0} # Skip the container check on ARM builders without cgroup support.
UPSTREAM_CACHE_URL=${UPSTREAM_CACHE_URL:-https://cache.nixos.org}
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
case "$RELEASE_PHASE" in
  all|build|sign) ;;
  *) echo "invalid release phase: $RELEASE_PHASE" >&2; exit 1 ;;
esac
case "$SIGN_MANIFEST" in
  0|1) ;;
  *) echo "invalid manifest signing flag: $SIGN_MANIFEST" >&2; exit 1 ;;
esac

build_env="$STATE_DIR/run/build-$v-$SYSTEM.env"
if [ "$RELEASE_PHASE" != sign ]; then
  mkdir -p "$STATE_DIR/run"
  rm -f -- "$build_env"
  if [ "$SKIP_CHECKS" = 1 ] && [ "$SYSTEM" = x86_64-linux ]; then
    echo "SKIP_CHECKS=1 is unsupported on x86_64-linux because the container behaviour check is required" >&2
    exit 1
  fi
  if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -S warning "$SRC_DIR"/host/*.sh
  fi
  # Building SYSTEM=aarch64-linux needs a native aarch64-linux builder (or binfmt emulation), because replaceDependencies evaluates a derivation for the target system.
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
  # No release without its checks. Only the container test needs cgroups.
  check_config=$NIX_CONFIG
  checks=("path:$src#checks.$SYSTEM."{formatting,bad-config,minimal-config,updates-channel-key-guard,scripts})
  if [ "$SKIP_CHECKS" != 1 ]; then
    checks+=("path:$src#checks.$SYSTEM.behaviour")
    check_config="experimental-features = nix-command flakes auto-allocate-uids cgroups
auto-allocate-uids = true
use-cgroups = true
system-features = nixos-test uid-range benchmark big-parallel"
  else
    echo "SKIP_CHECKS=1: skipping the container behaviour check on $SYSTEM" >&2
  fi
  (
    export NIX_CONFIG="$check_config"
    if [ "$(id -u)" -eq 0 ]; then export NIX_REMOTE=local; fi
    nix build --no-link "${checks[@]}"
  ) 2>>"$STATE_DIR/run/rel$v.log" || { tail -15 "$STATE_DIR/run/rel$v.log"; echo "checks failed: not released"; exit 1; }
  if [ "$(id -u)" -eq 0 ]; then
    ln -sfn "$sys" "/nix/var/nix/gcroots/rel$v"
    ln -sfn "$src" "/nix/var/nix/gcroots/src$v"
  else
    mkdir -p "$STATE_DIR/run/gcroots"
    nix-store --add-root "$STATE_DIR/run/gcroots/rel$v" --indirect --realise "$sys" >/dev/null
    nix-store --add-root "$STATE_DIR/run/gcroots/src$v" --indirect --realise "$src" >/dev/null
  fi
  printf 'src=%q\nsys=%q\nM=%q\n' "$src" "$sys" "$M" > "$build_env"
  if [ "$RELEASE_PHASE" = build ]; then
    echo "built $v $SYSTEM $sys"
    exit 0
  fi
else
  src='' sys='' M=''
  # shellcheck source=/dev/null
  source "$build_env"
  if ! [[ -f "$src/flake.nix" && -d "$sys" && "$M" == */bin/minisign && -x "$M" ]] ||
    ! nix path-info "$src" "$sys" "${M%/bin/minisign}" >/dev/null; then
    echo "invalid build outputs in $build_env" >&2
    exit 1
  fi
fi

if [ -n "$EXPECTED_CACHE_PUB_FILE" ]; then
  expected_cache_pub=$(tr -d '[:space:]' < "$EXPECTED_CACHE_PUB_FILE")
  cache_pub=$(nix key convert-secret-to-public < "$STATE_DIR/run/cache.sec")
  if [ -z "$expected_cache_pub" ] || [ "$cache_pub" != "$expected_cache_pub" ]; then
    echo "cache signing key does not match $EXPECTED_CACHE_PUB_FILE" >&2
    exit 1
  fi
fi

channel="$STATE_DIR/pub/channel"
cache_options="compression=zstd&compression-level=6&parallel-compression=true&want-mass-query=true&priority=30&secret-key=$STATE_DIR/run/cache.sec"
write_cache_info() {
  printf 'StoreDir: /nix/store\nWantMassQuery: 1\nPriority: 30\n' > "$1/nix-cache-info"
}

copy_cache() {
  if ! nix copy "$@" > "$STATE_DIR/run/copy$v.log" 2>&1; then
    tail -10 "$STATE_DIR/run/copy$v.log"
    echo "nix copy failed: not released" >&2
    return 1
  fi
}

filter_cache_path() {
  local source=$1 upstream=$2 work=$3 path=$4 hash narinfo status
  hash=${path##*/}
  hash=${hash%%-*}
  narinfo="$work/upstream/$hash.narinfo"
  if [ "$path" != "$source" ] && [[ "$hash" =~ ^[0-9a-df-np-sv-z]{32}$ ]] &&
    status=$(curl -q -sS --connect-timeout 5 --max-time 15 -o "$narinfo" -w '%{http_code}' -- "$upstream/$hash.narinfo") &&
    [ "$status" = 200 ] &&
    grep -Fxq "StorePath: $path" -- "$narinfo" &&
    grep -Eq '^URL: [^[:space:]]' -- "$narinfo" &&
    grep -Eq '^NarHash: [^[:space:]]' -- "$narinfo" &&
    grep -Eq '^Sig: [^[:space:]]' -- "$narinfo"; then
    ln -s -- "../upstream/$hash.narinfo" "$work/channel/$hash.narinfo"
  else
    rm -f -- "$narinfo"
    printf '%s\n' "$path"
  fi
}

copy_delta_cache() (
  upstream=${UPSTREAM_CACHE_URL%/}
  work=$(mktemp -d "$STATE_DIR/run/delta-cache.XXXXXXXX")
  trap 'rm -rf -- "$work"' EXIT
  mkdir -p "$work/channel/nar" "$work/upstream"
  # Nix checks references even with --no-recursive. Keep upstream metadata private
  # and promote only the files generated by nix copy into the channel.
  write_cache_info "$work/channel"
  { nix path-info -r "$sys" "$src" && printf '%s\n' "$src"; } | sort -u > "$work/closure"
  export -f filter_cache_path
  xargs -r -d '\n' -P 16 -n 1 bash -c 'filter_cache_path "$@"' _ "$src" "$upstream" "$work" \
    < "$work/closure" > "$work/delta"
  copy_cache --no-recursive --stdin --to "file://$work/channel?$cache_options" < "$work/delta"

  mkdir -p "$channel/nar"
  find "$work/channel/nar" -type f -exec mv -t "$channel/nar" -- {} +
  find "$work/channel" -maxdepth 1 -type f -name '*.narinfo' -exec mv -t "$channel" -- {} +
  mv -f -- "$work/channel/nix-cache-info" "$channel/nix-cache-info"
  grep -Fxq 'Priority: 30' "$channel/nix-cache-info"
  grep -Fxq 'WantMassQuery: 1' "$channel/nix-cache-info"

  total=$(wc -l < "$work/closure")
  copied=$(wc -l < "$work/delta")
  printf 'delta cache: copied %s of %s closure paths (%s already on %s)\n' \
    "$copied" "$total" "$((total - copied))" "${upstream#*://}"
)

mkdir -p "$channel"
if [ "$DELTA_CACHE" = 1 ]; then
  copy_delta_cache
else
  write_cache_info "$channel"
  copy_cache --to "file://$channel?$cache_options" "$sys" "$src"
fi
grep -vE "copying|^$" "$STATE_DIR/run/copy$v.log" | tail -3 || true
if [ "$SIGN_MANIFEST" = 1 ]; then
  release_key="$STATE_DIR/run/minisign.key"
  derived_pub="$STATE_DIR/run/derived-release.pub"
  rm -f -- "$derived_pub"
  if [ ! -f "$release_key" ]; then
    if [ -n "$EXPECTED_RELEASE_PUB_FILE" ]; then
      echo "missing release signing key: $release_key" >&2
      exit 1
    fi
    "$M" -G -W -p "$derived_pub" -s "$release_key" >/dev/null
  else
    "$M" -R -s "$release_key" -p "$derived_pub" >/dev/null
  fi
  release_pub=$(tail -n 1 "$derived_pub")
  if [ -n "$EXPECTED_RELEASE_PUB_FILE" ]; then
    expected_release_pub=$(tr -d '[:space:]' < "$EXPECTED_RELEASE_PUB_FILE")
    if [ -z "$expected_release_pub" ] || [ "$release_pub" != "$expected_release_pub" ]; then
      echo "release signing key does not match $EXPECTED_RELEASE_PUB_FILE" >&2
      exit 1
    fi
    release_pub=$expected_release_pub
  fi

  manifest="$STATE_DIR/rel/$v.json"
  printf '{"version":%s,"source":"%s","urgent":%s}\n' "$v" "$src" "$u" > "$manifest"
  "$M" -S -s "$release_key" -m "$manifest" -x "$manifest.minisig"
  "$M" -Vqm "$manifest" -P "$release_pub" -x "$manifest.minisig"
  printf '%s\n' "$release_pub" > "$STATE_DIR/pub/release.pub"
fi
echo "release $v $sys"
du -sh "$STATE_DIR/pub/channel"
