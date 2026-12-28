# A command is missing: install the Ubuntu package that has it, then run it. Only when the name leaves no doubt.
# COMMANDS line:  convert <tab> imagemagick
c=$1; shift; missing() { echo "bash: $c: command not found" >&2; exit 127; }
# On Ubuntu these names are a music tool and a calculator, but an agent means the coding agents Muse and Pi. Never guess here
case $c in muse|pi) missing;; esac
pkg=$(grep -m1 -P "^\Q$c\E\t" "$COMMANDS" | cut -f2); [ -n "$pkg" ] || missing
if [ "$(uname -m)" != x86_64 ]; then
  echo "first-use: $pkg is not available in arm64 apt tables yet; install native packages with nix/uv/npm/cargo or pass a local .deb" >&2
  exit 127
fi
apt-get install -qq "$pkg" >&2 || missing
for d in /usr/bin "$HOME/.local/bin" "$HOME/.local/state/root/usr/bin"; do [ -x "$d/$c" ] && exec "$d/$c" "$@"; done; missing
