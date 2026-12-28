#!/bin/bash
# start.sh <name> <base-image> <ssh-port>: fresh VM with a fixed address 10.0.2.50, like most rented servers
set -eu; cd ~/senorvps-vm; n=$1 base=$2 port=$3; mkdir -p run/$n
Q="podman run --rm -v $HOME/senorvps-vm:/s -w /s localhost/senorvps-qemu"
cat > run/$n/user-data <<U
#cloud-config
hostname: $n
users:
  - name: admin
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    primary_group: users
    shell: /bin/bash
    ssh_authorized_keys: ["$(cat run/key.pub)"]
package_update: false
U
cat > run/$n/network <<U
version: 2
ethernets:
  uplink:
    match: {macaddress: "52:54:00:12:34:56"}
    dhcp4: false
    dhcp6: false
    accept-ra: false
    addresses: [10.0.2.50/24]
    routes: [{to: 0.0.0.0/0, via: 10.0.2.2}]
    nameservers: {addresses: [10.0.2.3]}
U
printf 'instance-id: %s\nlocal-hostname: %s\n' $n $n > run/$n/meta
$Q sh -c "qemu-img create -q -f qcow2 -F qcow2 -b /s/img/$base run/$n/disk.qcow2 26G && cloud-localds -N run/$n/network run/$n/seed.img run/$n/user-data run/$n/meta"
exec ~/senorvps-vm/vm/power.sh $n $port
