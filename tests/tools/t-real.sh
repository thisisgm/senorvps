#!/bin/bash
cd /w/node || exit
timeout 60 node real.mjs chrome > /w/p-chrome.txt 2>&1 & A=$!
timeout 60 node real.mjs blood > /w/p-blood.txt 2>&1 & B=$!
wait $A $B
echo "== chrome"; cat /w/p-chrome.txt; echo "== blood"; cat /w/p-blood.txt; tail -3 /w/bb-serve.log
