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
  local name=$1 repo=$2 pattern=$3 body
  body=$(gh api "repos/$repo/releases/latest") || {
    echo "failed to fetch release for $name" >&2
    return 1
  }
  jq -ce --arg n "$name" --arg p "$pattern" '
    ([.assets[] | select(.name | test($p))][0] // null) as $a |
    if $a == null then
      error("no file for \($n)")
    else
      ($a.browser_download_url // "") as $url |
      (($a.digest // "") | sub("^sha256:"; "")) as $sha |
      ((.tag_name // "") | sub("^[^0-9]*"; "")) as $ver |
      if (($ver | length) > 0) and ($url | startswith("https://")) and ($sha | test("^[0-9a-f]{64}$")) then
        {($n): {version: $ver, url: $url, sha256: $sha}}
      else
        error("invalid release metadata for \($n)")
      end
    end
  ' <<<"$body"
}

get_git() {
  local version url sha
  version=$(
    git ls-remote --tags --refs https://github.com/git/git.git 'refs/tags/v2.*' |
      sed 's|.*refs/tags/v||' |
      grep -E '^[0-9]+(\.[0-9]+)+$' |
      sort -V |
      tail -1
  ) || { echo "no git version" >&2; return 1; }
  [ -n "$version" ] || { echo "no git version" >&2; return 1; }
  url="https://mirrors.edge.kernel.org/pub/software/scm/git/git-${version}.tar.xz"
  sha=$(
    curl -fsSL https://mirrors.edge.kernel.org/pub/software/scm/git/sha256sums.asc |
      awk -v f="git-${version}.tar.xz" '$2 == f { print $1; exit }'
  ) || { echo "failed to fetch checksum for git" >&2; return 1; }
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid checksum for git" >&2; return 1; }
  jq -cn --arg n git --arg v "$version" --arg u "$url" --arg h "$sha" '{($n): {version: $v, url: $u, sha256: $h}}'
}

get_agent_browser() {
  local release version url sha npm_meta npm_url npm_hash
  release=$(gh api repos/vercel-labs/agent-browser/releases/latest) || {
    echo "failed to fetch release for agent-browser" >&2
    return 1
  }
  version=$(jq -r '(.tag_name // "") | sub("^[^0-9]*"; "")' <<<"$release")
  url=$(jq -r '([.assets[] | select(.name == "agent-browser-linux-musl-x64")][0].browser_download_url // "")' <<<"$release")
  sha=$(jq -r '(([.assets[] | select(.name == "agent-browser-linux-musl-x64")][0].digest // "") | sub("^sha256:"; ""))' <<<"$release")
  [ -n "$version" ] || { echo "no version for agent-browser" >&2; return 1; }
  [[ "$url" == https://* ]] || { echo "invalid url for agent-browser" >&2; return 1; }
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid checksum for agent-browser" >&2; return 1; }
  npm_meta=$(curl -fsSL "https://registry.npmjs.org/agent-browser/${version}") || {
    echo "failed to fetch npm metadata for agent-browser" >&2
    return 1
  }
  npm_url=$(jq -r '.dist.tarball // ""' <<<"$npm_meta")
  npm_hash=$(jq -r '.dist.integrity // ""' <<<"$npm_meta")
  [[ "$npm_url" == https://* ]] || { echo "invalid npm url for agent-browser" >&2; return 1; }
  [[ "$npm_hash" =~ ^sha512- ]] || { echo "invalid npm hash for agent-browser" >&2; return 1; }
  jq -cn --arg n "agent-browser" --arg v "$version" --arg u "$url" --arg h "$sha" --arg nu "$npm_url" --arg nh "$npm_hash" \
    '{($n): {version: $v, url: $u, sha256: $h, npm_url: $nu, npm_hash: $nh}}'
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
  local release version url sha src_hash
  release=$(gh api repos/anomalyco/blood/releases/latest) || {
    echo "failed to fetch release for blood" >&2
    return 1
  }
  version=$(jq -r '(.tag_name // "") | sub("^[^0-9]*"; "")' <<<"$release")
  url=$(jq -r '([.assets[] | select(.name | endswith("linux-x86_64.tar.gz"))][0].browser_download_url // "")' <<<"$release")
  sha=$(jq -r '(([.assets[] | select(.name | endswith("linux-x86_64.tar.gz"))][0].digest // "") | sub("^sha256:"; ""))' <<<"$release")
  [ -n "$version" ] || { echo "no version for blood" >&2; return 1; }
  [[ "$url" == https://* ]] || { echo "invalid url for blood" >&2; return 1; }
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid checksum for blood" >&2; return 1; }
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
  jq -cn --arg n blood --arg v "$version" --arg u "$url" --arg h "$sha" --arg sh "$src_hash" \
    '{($n): {version: $v, url: $u, sha256: $h, src_hash: $sh}}'
}

validate_json() {
  jq -e '
    def valid_version: type == "string" and length > 0 and test("^[0-9A-Za-z.+_-]+$");
    def https_url: type == "string" and startswith("https://");
    def sha256_hex: type == "string" and test("^[0-9a-f]{64}$");
    (keys | sort) == (["rg", "yq", "kache", "ast-grep", "delta", "just", "lazygit", "docker-compose", "shellcheck", "uv", "mold", "pnpm", "crun", "gh", "bun", "git", "agent-browser", "blood"] | sort) and
    (all(.[]; (.version | valid_version) and (.url | https_url) and (.sha256 | sha256_hex))) and
    (.["agent-browser"].npm_url | https_url) and
    (.["agent-browser"].npm_hash | type == "string" and test("^sha512-[A-Za-z0-9+/]{86}==$")) and
    (.blood.src_hash | type == "string" and test("^sha256-[A-Za-z0-9+/]{43}=$"))
  ' >/dev/null
}

build_json() {
  {
    while read -r name repo pattern; do
      get "$name" "$repo" "$pattern"
    done <<'L'
rg BurntSushi/ripgrep x86_64-unknown-linux-musl.tar.gz$
yq mikefarah/yq ^yq_linux_amd64$
kache kunobi-ninja/kache x86_64-unknown-linux-musl.tar.gz$
ast-grep ast-grep/ast-grep app-x86_64-unknown-linux-gnu.zip$
delta dandavison/delta x86_64-unknown-linux-musl.tar.gz$
just casey/just x86_64-unknown-linux-musl.tar.gz$
lazygit jesseduffield/lazygit linux_x86_64.tar.gz$
docker-compose docker/compose ^docker-compose-linux-x86_64$
shellcheck koalaman/shellcheck linux.x86_64.tar.gz$
uv astral-sh/uv ^uv-x86_64-unknown-linux-musl.tar.gz$
mold rui314/mold x86_64-linux.tar.gz$
pnpm pnpm/pnpm ^pnpm-linux-x64.tar.gz$
crun containers/crun ^crun-[0-9.]+-linux-amd64$
gh cli/cli linux_amd64.tar.gz$
bun oven-sh/bun ^bun-linux-x64-baseline.zip$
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
