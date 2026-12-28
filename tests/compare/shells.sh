#!/bin/bash
# Every tool that t3OS names, looked up and run from each place an agent starts programs. Prints only what fails.
tools=$(cat "$1"); n=0
probe='for c in $0; do command -v "$c" >/dev/null 2>&1 || printf "%s " "$c"; done'
show(){ printf '%-22s missing: %s\n' "$1" "$2"; }
show 'bash -c (Claude)'  "$(bash -c "$probe" "$tools")"
show 'bash -lc (Codex)'  "$(env -i HOME=$HOME USER=$USER XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR PATH=/usr/bin:/bin bash -lc "$probe" "$tools")"
show 'sh -c'             "$(sh -c "$probe" "$tools")"
show 'bash -i'           "$(bash -ic "$probe" "$tools" 2>/dev/null)"
show 'python, no shell'  "$(python3 -c 'import shutil,sys;print(*[c for c in sys.argv[1].split() if not shutil.which(c)])' "$tools")"
show 'node, no shell'    "$(node -e 'const{spawnSync:s}=require("child_process");console.log(process.argv[1].split(/\s+/).filter(c=>c&&s("which",[c]).status).join(" "))' "$tools")"
show 'service'           "$(systemd-run --user -q --pipe --wait --expand-environment=no bash -c "$probe" "$tools" 2>&1)"
for s in zsh fish; do command -v $s >/dev/null && show "$s" "$($s -c "for c in $(echo $tools)$([ $s = fish ] && echo '; command -q $c; or echo $c; end' || echo '; do command -v $c >/dev/null || printf "%s " $c; done')" 2>&1 | tr '\n' ' ')"; done
echo "SHELL=$SHELL"; bash -c 'echo $BASH_VERSION'; printf 'a b\nc\n' | bash -c 'mapfile -t x; echo "arrays ${#x[@]}"'
