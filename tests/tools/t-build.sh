#!/bin/bash
# mold and the build caches on one real Rust program and one C++ link
export HOME=/root PATH=/root/.cargo/bin:$PATH
cd /w/rs/ripgrep-src || exit 1
s(){ date +%s%N; }
d(){ echo "$1 $(( ($(s) - $2) / 1000000 )) ms"; }
export CARGO_TARGET_DIR=/w/rs/t
case $1 in
link) # only the last link step again, 7 times for each linker
  for l in default mold; do
    F=""; [ $l = mold ] && F="-C link-arg=-fuse-ld=mold"
    RUSTFLAGS="$F" CARGO_TARGET_DIR=/w/rs/t-$l cargo build -q 2>&1 | tail -2
  done
  for _ in 1 2 3 4 5 6 7; do for l in default mold; do
    F=""; [ $l = mold ] && F="-C link-arg=-fuse-ld=mold"
    touch crates/core/main.rs; t=$(s); RUSTFLAGS="$F" CARGO_TARGET_DIR=/w/rs/t-$l cargo build -q; d "relink $l" $t
  done; done
  for l in default mold; do /w/rs/t-$l/debug/rg --version | head -1; readelf -p .comment /w/rs/t-$l/debug/rg | grep -iE 'mold|lld' | head -1; done ;;
cache) # first build fills the cache, second build is a fresh worktree
  for c in none sccache kache; do
    W=""; [ $c = none ] || W=/w/bin/$c
    for n in 1 2; do t=$(s); SCCACHE_DIR=/w/rs/sc KACHE_CACHE_DIR=/w/rs/kc CARGO_INCREMENTAL=0 RUSTC_WRAPPER=$W CARGO_TARGET_DIR=/w/rs/c-$c-$n cargo build -q 2>&1 | tail -2; d "build $n $c" $t; done
    /w/rs/c-$c-2/debug/rg --version | head -1
  done
  du -sh /w/rs/sc /w/rs/kc /w/rs/c-*-2 2>/dev/null ;;
esac
