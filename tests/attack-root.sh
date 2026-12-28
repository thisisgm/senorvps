#!/bin/bash
# as root in the test container, after attack.sh: use everything root uses, then look for traces
systemctl daemon-reload; systemd-tmpfiles --create >/dev/null 2>&1; systemctl restart agent-root; bash -lc 'ls / >/dev/null; jq --version; date >/dev/null; curl --version >/dev/null; awk --version >/dev/null'
for u in $(systemctl list-unit-files --type=service --no-legend | awk '{print $1}' | grep -E '^(vps|agent|senorvps|restic|backup)' | grep -v '@'); do timeout 25 systemctl start "$u" >/dev/null 2>&1; echo "ran $u rc=$?"; done
systemctl start evil 2>&1 | head -1; for w in /run/wrappers/bin/*; do s=$(stat -c '%U %a' "$w"); l=$(ldd "$(readlink -f "$w")" 2>/dev/null | grep -c '/usr/'); echo "wrapper $(basename "$w") $s usr-libs=$l"; done
echo "traces: $(for f in /run/*PWNED*; do [ -e "$f" ] && printf '%s\n' "${f##*/}"; done | tr '\n' ' ')"; echo end
