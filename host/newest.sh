#!/bin/bash
# newest.sh [--write <path>]: the newest official program of each pinned tool, with its checksum. Run before each release.
set -euo pipefail

usage() {
  echo "usage: host/newest.sh [--write <path>]" >&2
}

write_path=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --write)
      [ "$#" -ge 2 ] || { usage; exit 2; }
      write_path=$2
      shift 2
      ;;
    --write=*)
      write_path=${1#--write=}
      shift
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage
      exit 2
      ;;
  esac
done

get() {
  local name=$1 repo=$2 x86_pattern=$3 arm_pattern=$4 body
  body=$(gh api "repos/$repo/releases/latest") || {
    echo "failed to fetch release for $name" >&2
    return 1
  }
  jq -ce --arg n "$name" --arg x86 "$x86_pattern" --arg arm "$arm_pattern" '
    def asset($pattern; $arch):
      first(.assets[] | select(.name | test($pattern))) // error("no \($arch) file for \($n)") |
      {url: (.browser_download_url // ""), sha256: ((.digest // "") | sub("^sha256:"; ""))} |
      if (.url | startswith("https://")) and (.sha256 | test("^[0-9a-f]{64}$")) then
        .
      else
        error("invalid \($arch) release metadata for \($n)")
      end;
    ((.tag_name // "") | sub("^[^0-9]*"; "")) as $version |
    if ($version | length) > 0 then
      {($n): ({version: $version} + asset($x86; "x86_64") + {aarch64: asset($arm; "aarch64")})}
    else
      error("no version for \($n)")
    end
  ' <<<"$body"
}

get_git() {
  local version url sha
  version=$(
    git ls-remote --tags --refs https://github.com/git/git.git 'refs/tags/v[0-9].*' |
      sed 's|.*refs/tags/v||' |
      grep -E '^[0-9]+(\.[0-9]+)+$' |
      sort -V |
      tail -1
  ) || { echo "no git version" >&2; return 1; }
  [ -n "$version" ] || { echo "no git version" >&2; return 1; }
  url="https://mirrors.edge.kernel.org/pub/software/scm/git/git-${version}.tar.xz"
  sha=$(
    curl -fsSL https://mirrors.edge.kernel.org/pub/software/scm/git/sha256sums.asc |
      awk -v f="git-${version}.tar.xz" '$2 == f { print $1 }'
  ) || { echo "failed to fetch checksum for git" >&2; return 1; }
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid checksum for git" >&2; return 1; }
  jq -cn --arg n git --arg v "$version" --arg u "$url" --arg h "$sha" '{($n): {version: $v, url: $u, sha256: $h}}'
}

get_agent_browser() {
  local release version npm_meta npm_url npm_hash
  release=$(get agent-browser vercel-labs/agent-browser '^agent-browser-linux-musl-x64$' '^agent-browser-linux-musl-arm64$') || return 1
  version=$(jq -r '.["agent-browser"].version' <<<"$release")
  npm_meta=$(curl -fsSL "https://registry.npmjs.org/agent-browser/${version}") || {
    echo "failed to fetch npm metadata for agent-browser" >&2
    return 1
  }
  npm_url=$(jq -r '.dist.tarball // ""' <<<"$npm_meta")
  npm_hash=$(jq -r '.dist.integrity // ""' <<<"$npm_meta")
  [[ "$npm_url" == https://* ]] || { echo "invalid npm url for agent-browser" >&2; return 1; }
  [[ "$npm_hash" =~ ^sha512- ]] || { echo "invalid npm hash for agent-browser" >&2; return 1; }
  jq -c --arg nu "$npm_url" --arg nh "$npm_hash" \
    '.["agent-browser"] += {npm_url: $nu, npm_hash: $nh}' <<<"$release"
}

existing_blood_src_hash() {
  local version=$1 candidate
  for candidate in "${write_path:-}" os/pkgs/newest.json; do
    [ -n "$candidate" ] || continue
    [ -f "$candidate" ] || continue
    if jq -e --arg v "$version" '
      (.blood.version? == $v) and
      ((.blood.src_hash? | type) == "string") and
      ((.blood.src_hash? // "") | test("^sha256-[A-Za-z0-9+/]{43}=$"))
    ' "$candidate" >/dev/null 2>&1; then
      jq -r '.blood.src_hash' "$candidate"
      return 0
    fi
  done
  return 1
}

get_blood() {
  local release version src_hash
  release=$(get blood anomalyco/blood 'linux-x86_64\.tar\.gz$' 'linux-arm64\.tar\.gz$') || return 1
  version=$(jq -r '.blood.version' <<<"$release")
  if ! src_hash=$(existing_blood_src_hash "$version"); then
    command -v nix >/dev/null 2>&1 || {
      echo "blood version changed to $version and nix is unavailable: cannot compute src_hash" >&2
      return 1
    }
    src_hash=$(
      nix store prefetch-file --unpack --json "https://github.com/anomalyco/blood/archive/refs/tags/v${version}.tar.gz" |
        jq -r '.hash'
    ) || { echo "failed to compute src_hash for blood $version" >&2; return 1; }
    [[ "$src_hash" =~ ^sha256-[A-Za-z0-9+/]{43}=$ ]] || {
      echo "invalid src_hash for blood $version: $src_hash" >&2
      return 1
    }
  fi
  jq -c --arg sh "$src_hash" '.blood.src_hash = $sh' <<<"$release"
}

validate_json() {
  jq -e '
    def valid_version: type == "string" and length > 0 and test("^[0-9A-Za-z.+_-]+$");
    def https_url: type == "string" and startswith("https://");
    def sha256_hex: type == "string" and test("^[0-9a-f]{64}$");
    (keys | sort) == (["rg", "yq", "kache", "ast-grep", "delta", "just", "lazygit", "docker-compose", "shellcheck", "uv", "mold", "pnpm", "crun", "gh", "bun", "secretspec", "fcb", "git", "agent-browser", "blood"] | sort) and
    (all(.[]; (.version | valid_version) and (.url | https_url) and (.sha256 | sha256_hex))) and
    (all(del(.git)[]; (.aarch64.url | https_url) and (.aarch64.sha256 | sha256_hex))) and
    (.["agent-browser"].npm_url | https_url) and
    (.["agent-browser"].npm_hash | type == "string" and test("^sha512-[A-Za-z0-9+/]{86}==$")) and
    (.blood.src_hash | type == "string" and test("^sha256-[A-Za-z0-9+/]{43}=$"))
  ' >/dev/null
}

build_json() {
  {
    while read -r name repo x86_pattern arm_pattern; do
      get "$name" "$repo" "$x86_pattern" "$arm_pattern"
    done <<'L'
rg BurntSushi/ripgrep x86_64-unknown-linux-musl\.tar\.gz$ aarch64-unknown-linux-musl\.tar\.gz$
yq mikefarah/yq ^yq_linux_amd64$ ^yq_linux_arm64$
kache kunobi-ninja/kache x86_64-unknown-linux-musl\.tar\.gz$ aarch64-unknown-linux-musl\.tar\.gz$
ast-grep ast-grep/ast-grep ^app-x86_64-unknown-linux-gnu\.zip$ ^app-aarch64-unknown-linux-gnu\.zip$
delta dandavison/delta x86_64-unknown-linux-musl\.tar\.gz$ aarch64-unknown-linux-gnu\.tar\.gz$
just casey/just x86_64-unknown-linux-musl\.tar\.gz$ aarch64-unknown-linux-musl\.tar\.gz$
lazygit jesseduffield/lazygit linux_x86_64\.tar\.gz$ linux_arm64\.tar\.gz$
docker-compose docker/compose ^docker-compose-linux-x86_64$ ^docker-compose-linux-aarch64$
shellcheck koalaman/shellcheck linux\.x86_64\.tar\.gz$ linux\.aarch64\.tar\.gz$
uv astral-sh/uv ^uv-x86_64-unknown-linux-musl\.tar\.gz$ ^uv-aarch64-unknown-linux-musl\.tar\.gz$
mold rui314/mold x86_64-linux\.tar\.gz$ aarch64-linux\.tar\.gz$
pnpm pnpm/pnpm ^pnpm-linux-x64\.tar\.gz$ ^pnpm-linux-arm64\.tar\.gz$
crun containers/crun ^crun-[0-9.]+-linux-amd64$ ^crun-[0-9.]+-linux-arm64$
gh cli/cli linux_amd64\.tar\.gz$ linux_arm64\.tar\.gz$
bun oven-sh/bun ^bun-linux-x64-baseline\.zip$ ^bun-linux-aarch64\.zip$
secretspec cachix/secretspec ^secretspec-x86_64-unknown-linux-musl\.tar\.xz$ ^secretspec-aarch64-unknown-linux-musl\.tar\.xz$
fcb firecrawl/firecrawl-blood ^fcb-linux-x86_64$ ^fcb-linux-arm64$
L
    get_git
    get_agent_browser
    get_blood
  } | jq -s 'add'
}

json=$(build_json)
printf '%s\n' "$json" | validate_json || {
  echo "generated newest.json failed validation" >&2
  exit 1
}

if [ -n "$write_path" ]; then
  tmp="${write_path}.tmp.$$"
  trap 'rm -f -- "$tmp"' EXIT
  printf '%s\n' "$json" > "$tmp"
  mv -f -- "$tmp" "$write_path"
  trap - EXIT
else
  printf '%s\n' "$json"
fi
