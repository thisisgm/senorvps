# ldd (GNU C Library): npm looks for exactly these three words in /usr/bin/ldd to choose which programs to download
# ldd as programs from outside Nix are really started here: with the agent's /usr/lib
real=/run/current-system/sw/bin/ldd; case "${1:-}" in -* | "") exec $real "$@" ;; esac
for f in "$@"; do
  # programs built by Nix name their own loader
  if [ ! -f "$f" ] || head -c 4096 "$f" | grep -aq '/nix/store/[^/]*glibc'; then $real "$f"; continue; fi
  [ $# = 1 ] || echo "$f:"; /run/current-system/sw/share/nix-ld/lib/ld.so --library-path "${NIX_LD_LIBRARY_PATH:-/usr/lib}" --list "$f"
done
