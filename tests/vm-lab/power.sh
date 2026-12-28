#!/bin/bash
# power.sh <name> <ssh-port>: switch the VM on. It shares the network of nixstead-nix, where the helper servers run
[ "$(df --output=avail -BG / | tail -1 | tr -dc 0-9)" -ge 20 ] || { echo "under 20 GB free: stop"; exit 1; }
cd ~/nixstead-vm || exit; n=$1 port=$2; mkdir -p run/$n; echo $port > run/$n/port
exec podman run -d --replace --name nixstead-$n --network=container:nixstead-nix --cpus 5 -m 5g --pids-limit 2000 -v ~/nixstead-vm:/s -w /s/run/$n localhost/nixstead-qemu \
 qemu-system-x86_64 -accel tcg,thread=multi -cpu max -smp 4 -m 3584 -nographic -monitor unix:mon,server,nowait -serial file:serial.log -display none \
 -drive file=disk.qcow2,if=virtio,cache=unsafe,discard=unmap,detect-zeroes=unmap -drive file=seed.img,if=virtio,format=raw \
 -netdev user,id=n0,hostfwd=tcp:127.0.0.1:$port-10.0.2.50:22 -device virtio-net-pci,netdev=n0,mac=52:54:00:12:34:56
