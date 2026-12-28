#!/run/current-system/sw/bin/bash
# Runs as root on the confirmed new system: delete the old one.
set -euo pipefail
if command -v vps-finish >/dev/null 2>&1; then
  exec vps-finish --yes
fi
[ -e /etc/NIXOS ] && mountpoint -q /run/vps/disk || { echo "not the new system: stop"; exit 1; }
# Confirmed in this run, or earlier: then the boot menu already starts the new system by itself, and this is no trial start
if [ ! -e /run/vps-confirmed ]; then
  grep -qx vps_default=1 < <(grub-editenv /run/vps/disk/boot/grub/grubenv list) && ! grep -q vps.trial /proc/cmdline || { echo "not confirmed: stop"; exit 1; }
fi
[ -d /run/vps/disk/nixos/vps ] && [ -d /run/vps/disk/nix/store ] || { echo "unexpected disk layout: stop"; exit 1; }
before=$(df --output=used -BM /run/vps/disk | tail -1)
for d in /run/vps/disk/* /run/vps/disk/.[!.]*; do
  case ${d#/run/vps/disk/} in nix|nixos|boot|lost+found) ;; *) [ -e "$d" ] || [ -L "$d" ] && rm -rf --one-file-system "$d" ;; esac
done
# The old menu pointed at files that are gone: ours is now the only one
printf 'set timeout=3\nif [ -f ($root)/boot/grub/custom.cfg ]; then source ($root)/boot/grub/custom.cfg; elif [ -f ($root)/grub/custom.cfg ]; then source ($root)/grub/custom.cfg; else source $prefix/custom.cfg; fi\n' > /run/vps/disk/boot/grub/grub.cfg.new
sed -i '1i if [ -s $prefix/grubenv ]; then load_env; fi\ninsmod part_gpt\ninsmod ext2' /run/vps/disk/boot/grub/grub.cfg.new
mv /run/vps/disk/boot/grub/grub.cfg.new /run/vps/disk/boot/grub/grub.cfg; sync
# The old kernels. Only the GRUB boot loader itself stays, and it now starts nothing but our menu
boot=/run/vps/disk/boot
if [ -d /run/vps/disk/nixos/vps ] && [ -s "${boot:?}/grub/custom.cfg" ]; then
  for f in "${boot:?}"/vmlinuz* "${boot:?}"/initrd.img* "${boot:?}"/System.map-* "${boot:?}"/config-* "${boot:?}"/grub/grub.cfg.old; do [ -e "$f" ] || [ -L "$f" ] || continue; rm -f -- "${f:?}"; done; sync
fi
echo "old system removed: used $before before, $(df --output=used -BM /run/vps/disk | tail -1) now"; ls /run/vps/disk
