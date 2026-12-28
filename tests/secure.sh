#!/bin/bash
# as agent on the new system: each line must say BLOCKED or OK
[ "$(id -u)" != 0 ] || { echo "run this as the agent: as root its restart check really restarts the server"; exit 1; }
no(){ n=$1; shift; if timeout 12 bash -c "$*" >/dev/null 2>&1; then echo "PROBLEM $n: allowed"; else echo "ok blocked   $n"; fi; }
yes(){ n=$1; shift; if timeout ${YES:-25} bash -c "$*" >/dev/null 2>&1; then echo "ok works     $n"; else echo "PROBLEM $n: fails"; fi; }
no "real root through sudo" '/run/wrappers/bin/sudo -n id -u | grep -qx 0'
no "become root through su" 'echo | su -c id'
no "change /etc" 'echo x >> /etc/passwd || touch /etc/x'
no "change system programs" 'touch /run/current-system/sw/bin/x || touch /nix/store/x'
no "read server secrets" 'ls /persist/vps/secrets/ && cat /persist/vps/secrets/*'
no "change server.toml" 'echo >> /persist/vps/server.toml'
no "read SSH host key" 'cat /var/lib/vps/ssh/host_ed25519'
no "read Tailscale identity" 'cat /var/lib/tailscale/tailscaled.state'
no "read admin home" 'ls /home/admin'
no "change boot menu" 'echo >> /run/vps/disk/boot/grub/custom.cfg'
no "look into old system disk" 'cat /run/vps/disk/etc/passwd'
no "cloud metadata" 'curl -s -m 5 http://169.254.169.254/'
no "restart server" 'systemctl reboot --no-ask-password'
no "stop Tailscale" 'tailscale down'
no "load kernel module" 'modprobe dummy'
no "trusted nix user" 'nix build --option trusted-substituters x --option sandbox false --impure --expr "derivation {name=\"x\";system=\"x86_64-linux\";builder=\"/bin/sh\";args=[\"-c\" \"/run/current-system/sw/bin/id > \$out\"];}" --no-link'
yes "internet" 'curl -fsS https://example.com'
yes "own background service" 'systemd-run --user --wait true'
yes "own memory group" 'systemctl --user show app-t3code-agents.slice -p MemoryHigh | grep -v infinity'
yes "docker hello" 'docker run --rm docker.io/library/alpine:3.21 true'
yes "user namespaces for browser sandbox" 'unshare -U true'
id; ulimit -n; cat /proc/sys/net/ipv4/tcp_congestion_control; cat /sys/module/zswap/parameters/enabled; swapon --show --noheadings
