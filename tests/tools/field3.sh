#!/bin/bash
# field3.sh <rivals.json> backup|cache|docker: backup programs, compile caches, Podman against rootless Docker. Runs as the agent, only in its own new folder.
R=$1; p(){ jq -r --arg n "$1" '.[$n]' "$R"; }; W=$(mktemp -d); cd "$W" || exit 1
ms(){ local s; s=$(date +%s%N); "$@" >"$W/out" 2>&1; local r=$?; echo "$(( ($(date +%s%N)-s)/1000000 )) ms$([ $r = 0 ] || echo " FAILED $r $(tail -n1 "$W/out" | cut -c1-140)")"; }
case $2 in
backup)
  S=$W/src; mkdir "$S"; cp -r /persist/bench/c/data/repo/{packages,apps} "$S/" 2>/dev/null; cp /persist/bench/c/data/{items.json,lines.txt} "$S/"; echo "source: $(du -sm "$S" | cut -f1) MB, $(find "$S" -type f | wc -l) files"
  export RESTIC_PASSWORD=x RUSTIC_PASSWORD=x BORG_PASSPHRASE=x KOPIA_PASSWORD=x KOPIA_CONFIG_PATH=$W/kopia.cfg KOPIA_CHECK_FOR_UPDATES=false RESTIC_CACHE_DIR=$W/c1 RUSTIC_CACHE_DIR=$W/c2 BORG_BASE_DIR=$W/c3 KOPIA_CACHE_DIRECTORY=$W/c4 KOPIA_LOG_DIR=$W/c5
  re=$(p restic)/bin/restic; ru=$(p rustic)/bin/rustic; bo=$(p borgbackup)/bin/borg; ko=$(p kopia)/bin/kopia
  $re -r r1 init >/dev/null 2>&1; $ru -r r2 init >/dev/null 2>&1; $bo init -e repokey-blake2 r3 >/dev/null 2>&1; $ko repository create filesystem --path "$W/r4" >/dev/null 2>&1
  mkdir o1 o2 o3 o4
  one(){ echo "$1: first $(ms bash -c "$2"), again $(ms bash -c "$2"), restore $(ms bash -c "$3"), size $(du -sm "$4" | cut -f1) MB, $("$(p diffutils)/bin/diff" -rq --no-dereference "$S" "$5" >/dev/null 2>&1 && echo files equal || echo FILES DIFFER)"; }
  one restic "$re -r r1 backup '$S'" "$re -r r1 restore latest:'$S' --target o1" r1 o1
  one rustic "$ru -r r2 backup '$S'" "$ru -r r2 restore latest:'$S' o2" r2 o2
  one borg "cd '$S' && $bo create '$W/r3::a'\$(date +%N) ." "cd '$W/o3' && $bo extract '$W/r3'::\$($bo list --last 1 --format '{archive}' '$W/r3')" r3 o3
  one kopia "$ko snapshot create '$S'" "$ko snapshot restore \$($ko snapshot list '$S' --json | jq -r '.[-1].id') '$W/o4'" r4 o4 ;;
cache)
  mkdir l; for i in $(seq 80); do printf '#include <string>\n#include <vector>\n#include <map>\nstd::map<std::string,std::vector<std::string>> m%s; int f%s(int x){ m%s[std::to_string(x)].push_back("a"); return m%s.size(); }\n' $i $i $i $i > l/$i.cc; done
  export CCACHE_DIR=$W/cc SCCACHE_DIR=$W/scc SCCACHE_SERVER_PORT=4399; cd l || exit
  echo "no cache: $(ms bash -c "ls *.cc | xargs -P4 -n1 sh -c 'g++ -g -O0 -c \$0 -o \$0.n.o'")"
  for c in ccache sccache; do b=$(p $c)/bin/$c; x="ls *.cc | xargs -P4 -n1 sh -c '$b g++ -g -O0 -c \$0 -o \$0.$c.o'"; echo "$c: first $(ms bash -c "$x"), again $(ms bash -c "$x"), $(ls *.$c.o | wc -l) files"; done; "$(p sccache)/bin/sccache" --stop-server >/dev/null 2>&1 ;;
docker)
  d=$(nix build --no-link --print-out-paths nixpkgs#docker | grep -v -- -man | head -1); unset DOCKER_HOST; mkdir run data; s="unix://$W/run/d.sock"
  PATH=$PATH:$d/bin XDG_RUNTIME_DIR=$W/run setsid timeout 80 "$d/bin/dockerd-rootless" --data-root "$W/data" --host "$s" >"$W/d.log" 2>&1 &
  for i in $(seq 40); do "$d/bin/docker" -H "$s" info >/dev/null 2>&1 && break; sleep .5; done
  im=docker.io/library/alpine:3.21; "$d/bin/docker" -H "$s" pull -q $im 2>&1 | tail -1; podman pull -q $im >/dev/null 2>&1
  for i in 1 2 3 4 5; do echo "docker $(ms "$d/bin/docker" -H "$s" run --rm $im true) | podman $(ms podman run --rm $im true)"; done
  echo "resident when idle: docker daemons $(ps -u "$USER" -o rss,comm | awk '/dockerd|containerd|rootlesskit/{s+=$1} END{print int(s/1024)}') MB, podman $(ps -u "$USER" -o rss,comm | awk '$2=="podman"{s+=$1} END{print int(s/1024)}') MB"; grep -iE "level=(fatal|error)" "$W/d.log" | tail -2 | cut -c1-200 ;;
esac
