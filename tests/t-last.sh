#!/bin/bash
for p in libyaml-0-2 ga68-m68k-linux-gnu node-outpipe librust-ruzstd-dev; do o=$(timeout 100 apt-get install -y $p 2>&1); echo "$p rc=$? $(tail -n1 <<<"$o" | cut -c1-150)"; done; ls /usr/lib/libyaml-0.so.2
