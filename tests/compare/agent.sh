#!/bin/bash
# agent.sh <model>: a real agent does everyday jobs without being told how. Prints whether the result is really there.
M=$1; cd "$(mktemp -d)" || exit; mkdir 1 2 3 4 5 6
j(){ local n=$1 want=$2; shift 2; ( cd "$n" || exit; git init -q .; s=$SECONDS; timeout 170 opencode run --auto -m "$M" "$*" > log 2>&1; r=$?; bash -c "$want" >check 2>&1 && echo "ok   job $n $((SECONDS-s))s" || echo "FAIL job $n rc=$r $((SECONDS-s))s in $PWD: $(tail -2 log check | tr '\n' ' ' | cut -c1-300)" ); }
j 1 'ffprobe -v error -show_entries format=duration -of csv=p=0 out.mp4 | grep -q "^2"' 'Make a 2 second test video named out.mp4 in this folder.' &
j 2 'file shot.png | grep -q PNG && [ $(stat -c %s shot.png) -gt 2000 ]' 'Create index.html with a red heading that says Hello, open it in a browser and save a screenshot as shot.png in this folder.' &
j 3 'grep -q 42 answer.txt && psql --version' 'Install PostgreSQL on this server, create a table with one number, 42, read it back with psql and write the result to answer.txt in this folder.' &
wait
j 4 'sleep 3; curl -fs localhost:8200/hello.txt | grep -q hi' 'Write hi to hello.txt and serve this folder on port 8200. The server must keep running after this chat has ended.' &
j 5 'cowsay hi && semver 1.2.3' 'Install the commands cowsay (with pnpm) and semver (with bun) globally, and check that both can be run by name.' &
j 6 './target/release/*[!.d] 2>/dev/null | grep -q 55 || cargo run -q --release | grep -q 55' 'Write a small Rust program in this folder, as a cargo project, that prints the sum of 1 to 10, and build it in release mode.' &
wait
