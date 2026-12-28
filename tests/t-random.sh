# t-random.sh <seed> <count>: random packages that ship a command. Installed, then every promised command must start without a missing library.
T=$(readlink -f /run/current-system/agent/bin/apt); T=$(grep -o '/nix/store/[^ ]*apt.tsv' $T | head -1); ok=0; n=0; declare -A K
for p in $(grep -P '\t(nix|deb)\t.*bin/' $T | cut -f1 | shuf --random-source=<(openssl enc -aes-128-ctr -pass pass:$1 -nosalt -pbkdf2 </dev/zero 2>/dev/null) -n $2); do n=$((n+1)); line=$(grep -m1 -P "^\Q$p\E\t" $T); k=$(cut -f2 <<<"$line")
  o=$(timeout 100 apt-get install -y $p 2>&1); r=$?; if [ $r != 0 ]; then echo "FAIL $k $p rc=$r: $(tail -n1 <<<"$o" | cut -c1-140)"; continue; fi
  bad=""; for b in $(cut -f4 <<<"$line" | tr ' ' '\n' | sed -n 's|^bin/||p' | head -4); do f=$(command -v $b) || { bad="$bad $b:absent"; continue; }
    f=$(readlink -f $f); head -c4 $f | grep -q ELF && { m=$(/usr/bin/ldd $f 2>/dev/null | grep 'not found' | head -1); [ -z "$m" ] || bad="$bad $b:$(echo $m | cut -d' ' -f1)"; }; done
  if [ -z "$bad" ]; then ok=$((ok+1)); else echo "BROKEN $k $p:$bad"; fi; done; echo "seed $1: $ok of $n work"
