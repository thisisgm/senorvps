#!/bin/bash
# newest.sh > os/pkgs/newest.json: the newest official program of each tool, with the checksum GitHub gives. Run before each release.
# Table: name, repository, pattern of the file for Linux x86-64
# --check-extra: same shape for agent-browser, blood and git, whose versions live in their own package files.
set -euo pipefail
get(){ gh api "repos/$2/releases/latest" | jq -ce --arg n "$1" --arg p "$3" '[.assets[]|select(.name|test($p))][0] as $a | {($n): {version: (.tag_name|sub("^[^0-9]*";"")), url: $a.browser_download_url, sha256: ($a.digest|sub("sha256:";""))}}' || { echo "no file for $1" >&2; exit 1; }; }
get_git(){
  local version url sha
  version=$(git ls-remote --tags --refs https://github.com/git/git.git 'refs/tags/v2.*' | sed 's|.*refs/tags/v||' | grep -E '^[0-9]+(\.[0-9]+)+$' | sort -V | tail -1)
  [ -n "$version" ] || { echo "no git version" >&2; exit 1; }
  url="https://mirrors.edge.kernel.org/pub/software/scm/git/git-${version}.tar.xz"
  sha=$(curl -fsSL https://mirrors.edge.kernel.org/pub/software/scm/git/sha256sums.asc | awk -v f="git-${version}.tar.xz" '$2 == f { print $1 }')
  [ -n "$sha" ] || { echo "no checksum for git" >&2; exit 1; }
  jq -cn --arg n git --arg v "$version" --arg u "$url" --arg h "$sha" '{($n): {version: $v, url: $u, sha256: $h}}'
}
if [ "${1:-}" = --check-extra ]; then
  {
    get agent-browser vercel-labs/agent-browser '^agent-browser-linux-musl-x64$'
    get blood anomalyco/blood 'linux-x86_64.tar.gz$'
    get_git
  } | jq -s 'add'
  exit 0
fi
while read -r name repo pattern; do get "$name" "$repo" "$pattern"; done <<'L' | jq -s 'add'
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
