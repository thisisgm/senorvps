#!/bin/bash
for _ in 1 2 3 4 5; do apt-get install -y -qq redis-server >/dev/null 2>&1; redis-cli ping; systemctl --user restart redis-server; redis-cli ping; done | sort | uniq -c
for p in xye noiz2sa flobopuyo; do apt-get install -y -qq $p >/dev/null 2>&1; command -v $p; done; bash -lc 'command -v xye'
