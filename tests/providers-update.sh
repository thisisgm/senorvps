#!/bin/bash
# providers-update.sh: lets T3's own automatic updater update every outdated provider. T3 waits a day per release; the test moves that day forward.
DB=~/.t3/userdata/statev2.sqlite; q(){ sqlite3 -init /dev/null -cmd '.timeout 8000' "$DB" "$1" 2>/dev/null; }
v(){ for c in claude codex opencode pi copilot; do printf '%s %s; ' $c "$($c --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"; done; echo; }
echo "$(date +%T) before: $(v)"; systemctl --user restart t3code
for i in $(seq 100); do sleep 5; [ "$(q 'select count(*) from provider_auto_update_releases')" -ge 5 ] && break; done
echo "$(date +%T) T3 lists $(q 'select count(*) from provider_auto_update_releases') outdated"; systemctl --user stop t3code; q 'update provider_auto_update_releases set install_at=0'; systemctl --user start t3code
for i in $(seq 110); do sleep 5; [ "$(q 'select count(*) from provider_auto_update_releases where attempts>0')" -ge 5 ] && break; done
echo "$(date +%T) after: $(v)"
for f in ~/.t3/caches/{claudeAgent,codex,opencode,pi,githubCopilot,fx,muse,antigravity}.json; do jq -r '[.instanceId,.version,.versionAdvisory.status,.status,.auth.status,((.updateState//{})|tostring)[0:160]]|map(tostring)|join(" | ")' "$f"; done
echo FINISHED
