#!/bin/bash
export HOME=/root PATH=/root/.cargo/bin:$PATH CARGO_INCREMENTAL=0 KACHE_CACHE_DIR=/w/rs/kc
W=/w/rs/wt
ms(){ date +%s%3N; }
b(){ t=$(ms); (cd "$1" && RUSTC_WRAPPER=/w/bin/kache CARGO_TARGET_DIR=$1/target cargo build -q "${@:2}") 2>&1 | grep -E '^error' ; echo "   $(( $(ms) - t )) ms"; }
v(){ KTEST=1 $1/target/debug/rg --version | head -1; }
sed -i 's/^pub fn ktest/\/\/\/ Test\npub fn ktest/' $W/b/crates/matcher/src/lib.rs
echo "3 library changed in b"; b $W/b; echo "   a: $(v $W/a)   b: $(v $W/b)"
sed -i 's/u32 { 7 }/u32 { 8 }/' $W/b/crates/matcher/src/lib.rs; b $W/b; echo "   b after 7 to 8: $(v $W/b)"
sed -i 's/u32 { 8 }/u32 { 7 }/' $W/b/crates/matcher/src/lib.rs; b $W/b; echo "   b back to 7: $(v $W/b)"
echo "4 folders named inside the programs"; for n in a b; do echo "   $n: $(strings -a $W/$n/target/debug/rg | grep -oE '/w/rs/(wt/[ab]|ripgrep-src|c-[a-z]+-[12])' | sort | uniq -c | tr '\n' ' ')"; done
echo "7 cache folder unwritable"; mkdir -p $W/c7; t=$(ms); (cd $W/a && KACHE_CACHE_DIR=/proc/nope RUSTC_WRAPPER=/w/bin/kache CARGO_TARGET_DIR=$W/c7 cargo build -q 2>&1 | grep -iE 'error|kache' | head -3); echo "   $(( $(ms) - t )) ms, $($W/c7/debug/rg --version | head -1)"
echo "8 tests"; (cd $W/b && RUSTC_WRAPPER=/w/bin/kache CARGO_TARGET_DIR=$W/b/target cargo test -q -p grep-matcher 2>&1 | grep 'test result' | head -2)
echo "left running: $(pgrep -a kache | head -3)"; du -sh /w/rs/kc; /w/bin/kache --help 2>&1 | grep -iE 'gc|size|clean|daemon|doctor' | head
