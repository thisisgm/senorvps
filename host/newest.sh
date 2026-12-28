#!/bin/bash
# newest.sh > os/pkgs/newest.json: the newest official program of each tool, with the checksum GitHub gives. Run before each release.
# Table: name, repository, pattern of the file for Linux x86-64
set -euo pipefail
get(){ gh api "repos/$2/releases/latest" | jq -ce --arg n "$1" --arg p "$3" '[.assets[]|select(.name|test($p))][0] as $a | {($n): {version: (.tag_name|sub("^[^0-9]*";"")), url: $a.browser_download_url, sha256: ($a.digest|sub("sha256:";""))}}' || { echo "no file for $1" >&2; exit 1; }; }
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
