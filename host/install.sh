#!/bin/bash
# Runs as root on the old Debian or Ubuntu. Early version: the addresses of the test release server are still fixed in here.
# Adds only: /nix, /nixos, /persist link, one GRUB file, two grubenv keys. install.sh <seconds-to-confirm>
set -euo pipefail
deadline=$1 pub=http://10.0.2.2:8099; t0=$(date +%s); step(){ echo "[$(( $(date +%s) - t0 ))s] $*"; }
[ "$(findmnt -no FSTYPE /)" = ext4 ] || { echo "disk is not ext4: stop, nothing changed"; exit 1; }
# GRUB save_env fails on layered block devices, which can cause rollback boot loops.
disk_ok(){
  local path=$1 src types t
  if [ "$path" = / ]; then src=$(findmnt -no SOURCE /); else src=$(findmnt -no SOURCE --target "$path"); fi
  [ -n "$src" ] || { echo "cannot find disk for $path: stop, nothing changed"; exit 1; }
  types=$(lsblk -no TYPE -s "$src") || { echo "cannot inspect disk for $path: stop, nothing changed"; exit 1; }
  [ -n "$types" ] || { echo "cannot inspect disk for $path: stop, nothing changed"; exit 1; }
  while read -r t; do
    [ -n "$t" ] || continue
    case $t in part|disk) ;; *) echo "$path is on $t ($src): GRUB needs plain partitions, not LVM, RAID or dm-crypt: stop, nothing changed"; exit 1 ;; esac
  done <<< "$types"
}
disk_ok /; disk_ok /boot/grub
need=@NEED_GB@   # pack.sh fills in the four @...@ values
[ "$(df --output=avail -BG / | tail -1 | tr -dc 0-9)" -ge $need ] || { echo "needs $need GB free: stop, nothing changed"; exit 1; }
[ ! -e /nix ] || [ -e /nix/unpacked ] || { echo "/nix exists already: stop, nothing changed"; exit 1; }
command -v zstd >/dev/null || { apt-get update -qq; apt-get install -y -qq zstd >/dev/null; }
if [ -e /nix/unpacked ]; then step "system already here"; else step "download system"
  # Unpack beside its final place while the checksum is made. Nothing from it runs before the checksum is right.
  rm -rf /senorvps.part; mkdir /senorvps.part
  got=$(curl -fsS $pub/system.tar.zst | tee >(tar -C /senorvps.part --zstd -xf - >&2 && echo 0 > /senorvps.part/tar-result || echo 1 > /senorvps.part/tar-result) | sha256sum | cut -d' ' -f1) || true   # a failed download fails the check below
  for _ in $(seq 600); do [ -s /senorvps.part/tar-result ] && break; sleep 1; done
  if [ "$got" != "@SYSTEM_SHA256@" ] || [ "$(cat /senorvps.part/tar-result)" != 0 ]; then rm -rf /senorvps.part; echo "download is damaged or not ours: stop, nothing changed"; exit 1; fi
  touch /senorvps.part/nix/unpacked; mv /senorvps.part/nix /nix; rm -rf /senorvps.part; fi
sys=$(cat /nix/first-system); step "unpacked $(basename "$sys")"
"$sys/sw/bin/nix-store" --load-db < /nix/registration
mkdir -p /nix/var/nix/profiles /nix/var/nix/gcroots; ln -sfn "$sys" /nix/var/nix/profiles/system-1-link; ln -sfn system-1-link /nix/var/nix/profiles/system
ln -sfn /nix/var/nix/profiles /nix/var/nix/gcroots/profiles
mkdir -p /nixos/vps/{network,update} /nixos/var/lib/vps/ssh /nixos/etc; ln -sfn /nixos /persist
toml=/nixos/vps/server.toml.new
curl -fsS "$pub/server.toml" -o "$toml" || { rm -f -- "$toml"; echo "download of server.toml failed: stop"; exit 1; }
if [ "$(sha256sum "$toml" | cut -d' ' -f1)" != "@TOML_SHA256@" ]; then
  rm -f -- "$toml"; echo "server.toml checksum mismatch: stop" >&2; exit 1
fi
mv -f -- "$toml" /nixos/vps/server.toml
echo '@RELEASE_KEY@' > /nixos/vps/release.pub
sha256sum /nixos/vps/server.toml | cut -c1-16 > /nixos/vps/update/toml
tr -d '\n' < /etc/machine-id > /nixos/etc/machine-id; echo >> /nixos/etc/machine-id
install -m 600 /etc/ssh/ssh_host_ed25519_key /nixos/var/lib/vps/ssh/host_ed25519; install -m 644 /etc/ssh/ssh_host_ed25519_key.pub /nixos/var/lib/vps/ssh/host_ed25519.pub
step "copy network settings"
python3 - > /nixos/vps/network/10-uplink.network <<'P'
import json, os, subprocess as s, sys
ip=lambda *a: json.loads(s.check_output(["ip","-j",*a]))
def route_hop(r, want_dev=None, need_gw=True):
    if not r:
        return None, None
    hops = r.get("nexthops") or [r]
    for h in hops:
        d = h.get("dev") or r.get("dev")
        g = h.get("gateway") or (r.get("gateway") if h is r else None)
        if not d or (want_dev and d != want_dev):
            continue
        if need_gw and not g:
            continue
        return d, g
    return None, None
rs4=ip("-4","route","show","default"); rs6=ip("-6","route","show","default")
r4=rs4[0] if rs4 else None
dev=g4=g6=None; ra=False
if r4:
    dev,g4=route_hop(r4, need_gw=True)
    if not dev:
        print("no usable IPv4 default route gateway: stop", file=sys.stderr)
        sys.exit(1)
    for r in rs6:
        if not route_hop(r, want_dev=dev, need_gw=False)[0]:
            continue
        if r.get("protocol")=="ra":
            ra=True
        else:
            _,g6=route_hop(r, want_dev=dev, need_gw=True)
            if not g6:
                print("IPv6 default route has no gateway: stop", file=sys.stderr)
                sys.exit(1)
        break
else:
    for r in rs6:
        dra=r.get("protocol")=="ra"
        d,g=route_hop(r, need_gw=not dra)
        if d:
            dev,g6,ra=d,(None if dra else g),dra
            break
    if rs6 and not dev:
        print("no usable IPv6 default route gateway: stop", file=sys.stderr)
        sys.exit(1)
if not dev:
    print("no default route found: stop", file=sys.stderr)
    sys.exit(1)
l=ip("addr","show","dev",dev)[0]
print(f"[Match]\nPermanentMACAddress={l['address']}\n\n[Network]\nDHCP=no\nIPv6AcceptRA={'yes' if ra else 'no'}")
for a in l["addr_info"]:
    if a["scope"]=="global": print(f"Address={a['local']}/{a['prefixlen']}")
f="/run/systemd/resolve/resolv.conf"; f=f if os.path.exists(f) else "/etc/resolv.conf"
for d in open(f):
    if d.startswith("nameserver"): print("DNS="+d.split()[1])
if g6: print(f"\n[Route]\nGateway={g6}\nGatewayOnLink=yes")
if g4: print(f"\n[Route]\nGateway={g4}\nGatewayOnLink=yes")
P
uuid=$(findmnt -no UUID /); bootuuid=$(findmnt -no UUID --target /boot/grub | head -1); bootfs=$(findmnt -no FSTYPE --target /boot/grub | head -1); mkdir -p /run/vps/disk; mountpoint -q /run/vps/disk || mount --bind / /run/vps/disk
sub(){ echo "UUID=$uuid:$1:ext4:X-mount.subdir=$2,noatime"; }
params="rd.systemd.mount-extra=$(sub /sysroot/nix nix) rd.systemd.mount-extra=$(sub /sysroot/persist nixos) systemd.mount-extra=UUID=$uuid:/run/vps/disk:ext4:noatime"
if [ "$(findmnt -no TARGET --target /boot/grub | head -1)" != / ]; then
  mountpoint -q /run/vps/disk/boot || mount --bind /boot /run/vps/disk/boot
  params="$params systemd.mount-extra=UUID=$bootuuid:/run/vps/disk/boot:$bootfs"
fi
printf 'UUID=%s\nGRUBDIR=/run/vps/disk/boot/grub\nPARAMS="%s"\n' "$uuid" "$params" > /nixos/vps/disk.env
step "boot entry"
TRIAL=install DEADLINE=$deadline "$sys/sw/bin/vps-boot" "$sys" trial
grub-editenv /boot/grub/grubenv set vps_try=1; sync
step "ready to restart"; df -h / | tail -1
