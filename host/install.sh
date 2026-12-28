#!/bin/bash
# Runs as root on the old Debian or Ubuntu. Early version: the addresses of the test release server are still fixed in here.
# Adds only: /nix, /nixos, /persist link, one GRUB file, two grubenv keys. install.sh <seconds-to-confirm>
set -euo pipefail
deadline=$1 pub=http://10.0.2.2:8099; t0=$(date +%s); step(){ echo "[$(( $(date +%s) - t0 ))s] $*"; }
[ "$(findmnt -no FSTYPE /)" = ext4 ] || { echo "disk is not ext4: stop, nothing changed"; exit 1; }
need=@NEED_GB@   # pack.sh fills in the three @...@ values
[ "$(df --output=avail -BG / | tail -1 | tr -dc 0-9)" -ge $need ] || { echo "needs $need GB free: stop, nothing changed"; exit 1; }
[ ! -e /nix ] || [ -e /nix/unpacked ] || { echo "/nix exists already: stop, nothing changed"; exit 1; }
command -v zstd >/dev/null || { apt-get update -qq; apt-get install -y -qq zstd >/dev/null; }
if [ -e /nix/unpacked ]; then step "system already here"; else step "download system"
  # Unpack beside its final place while the checksum is made. Nothing from it runs before the checksum is right.
  rm -rf /nixstead.part; mkdir /nixstead.part
  got=$(curl -fsS $pub/system.tar.zst | tee >(tar -C /nixstead.part --zstd -xf - >&2 && echo 0 > /nixstead.part/tar-result || echo 1 > /nixstead.part/tar-result) | sha256sum | cut -d' ' -f1) || true   # a failed download fails the check below
  for _ in $(seq 600); do [ -s /nixstead.part/tar-result ] && break; sleep 1; done
  if [ "$got" != "@SYSTEM_SHA256@" ] || [ "$(cat /nixstead.part/tar-result)" != 0 ]; then rm -rf /nixstead.part; echo "download is damaged or not ours: stop, nothing changed"; exit 1; fi
  touch /nixstead.part/nix/unpacked; mv /nixstead.part/nix /nix; rm -rf /nixstead.part; fi
sys=$(cat /nix/first-system); step "unpacked $(basename "$sys")"
"$sys/sw/bin/nix-store" --load-db < /nix/registration
mkdir -p /nix/var/nix/profiles /nix/var/nix/gcroots; ln -sfn "$sys" /nix/var/nix/profiles/system-1-link; ln -sfn system-1-link /nix/var/nix/profiles/system
ln -sfn /nix/var/nix/profiles /nix/var/nix/gcroots/profiles
mkdir -p /nixos/vps/{network,update} /nixos/var/lib/vps/ssh /nixos/etc; ln -sfn /nixos /persist
curl -fsS $pub/server.toml -o /nixos/vps/server.toml; echo '@RELEASE_KEY@' > /nixos/vps/release.pub
sha256sum /nixos/vps/server.toml | cut -c1-16 > /nixos/vps/update/toml
tr -d '\n' < /etc/machine-id > /nixos/etc/machine-id; echo >> /nixos/etc/machine-id
install -m 600 /etc/ssh/ssh_host_ed25519_key /nixos/var/lib/vps/ssh/host_ed25519; install -m 644 /etc/ssh/ssh_host_ed25519_key.pub /nixos/var/lib/vps/ssh/host_ed25519.pub
step "copy network settings"
python3 - > /nixos/vps/network/10-uplink.network <<'P'
import json, os, subprocess as s
ip=lambda *a: json.loads(s.check_output(["ip","-j",*a]))
r=ip("-4","route","show","default")[0]; l=ip("addr","show","dev",r["dev"])[0]
print(f"[Match]\nPermanentMACAddress={l['address']}\n\n[Network]\nDHCP=no\nIPv6AcceptRA=no")
for a in l["addr_info"]:
    if a["scope"]=="global": print(f"Address={a['local']}/{a['prefixlen']}")
f="/run/systemd/resolve/resolv.conf"; f=f if os.path.exists(f) else "/etc/resolv.conf"
for d in open(f):
    if d.startswith("nameserver"): print("DNS="+d.split()[1])
print(f"\n[Route]\nGateway={r['gateway']}\nGatewayOnLink=yes")
P
uuid=$(findmnt -no UUID /); bootuuid=$(findmnt -no UUID --target /boot/grub | head -1); bootfs=$(findmnt -no FSTYPE --target /boot/grub | head -1); mkdir -p /run/vps/disk; mountpoint -q /run/vps/disk || mount --bind / /run/vps/disk
sub(){ echo "UUID=$uuid:$1:ext4:X-mount.subdir=$2"; }
params="rd.systemd.mount-extra=$(sub /sysroot/nix nix) rd.systemd.mount-extra=$(sub /sysroot/persist nixos) systemd.mount-extra=UUID=$uuid:/run/vps/disk:ext4"
if [ "$(findmnt -no TARGET --target /boot/grub | head -1)" != / ]; then
  mountpoint -q /run/vps/disk/boot || mount --bind /boot /run/vps/disk/boot
  params="$params systemd.mount-extra=UUID=$bootuuid:/run/vps/disk/boot:$bootfs"
fi
printf 'UUID=%s\nGRUBDIR=/run/vps/disk/boot/grub\nPARAMS="%s"\n' "$uuid" "$params" > /nixos/vps/disk.env
step "boot entry"
TRIAL=install DEADLINE=$deadline "$sys/sw/bin/vps-boot" "$sys" trial
grub-editenv /boot/grub/grubenv set vps_try=1; sync
step "ready to restart"; df -h / | tail -1
