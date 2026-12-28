#!/bin/bash
# newest.sh: the newest release of every tool we ship or compare, from its makers on GitHub. One line each: name, version, date.
one(){ r=$(gh api "repos/$2/releases/latest" -q '.tag_name+" "+.published_at[0:10]' 2>/dev/null) || r=$(gh api "repos/$2/tags?per_page=60" -q '[.[].name|select(test("rc|alpha|beta|dev|pre")|not)][0]' 2>/dev/null); echo "$1 $r"; }
while read -r n repo; do one "$n" "$repo" & done <<'L'
blood anomalyco/blood
agent-browser vercel-labs/agent-browser
kache kunobi-ninja/kache
ripgrep BurntSushi/ripgrep
fd sharkdp/fd
sd chmln/sd
delta dandavison/delta
ast-grep ast-grep/ast-grep
lazygit jesseduffield/lazygit
tmux tmux/tmux
btop aristocratos/btop
just casey/just
hyperfine sharkdp/hyperfine
tokei XAMPPRocky/tokei
mold rui314/mold
wild wild-linker/wild
sccache mozilla/sccache
ccache ccache/ccache
pnpm pnpm/pnpm
bun oven-sh/bun
uv astral-sh/uv
deno denoland/deno
yq mikefarah/yq
jq jqlang/jq
jaq 01mf02/jaq
gojq itchyny/gojq
git git/git
gh cli/cli
restic restic/restic
rustic rustic-rs/rustic
kopia kopia/kopia
borg borgbackup/borg
podman containers/podman
crun containers/crun
youki youki-dev/youki
runc opencontainers/runc
compose docker/compose
moby moby/moby
zstd facebook/zstd
pigz madler/pigz
libvips libvips/libvips
ImageMagick ImageMagick/ImageMagick
yt-dlp yt-dlp/yt-dlp
ffmpeg FFmpeg/FFmpeg
gitoxide GitoxideLabs/gitoxide
bfs tavianator/bfs
ugrep Genivia/ugrep
uutils uutils/coreutils
scc boyter/scc
zellij zellij-org/zellij
direnv direnv/direnv
shellcheck koalaman/shellcheck
mise jdx/mise
L
wait
