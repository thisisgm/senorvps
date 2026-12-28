#!/bin/bash
time apt-get install -y musl-tools; printf '#include <stdio.h>\nint main(){puts("musl static");}' > /tmp/m.c; musl-gcc -static /tmp/m.c -o /tmp/m && /tmp/m; gcc /tmp/m.c -o /tmp/g && /tmp/g && echo gcc still fine; ls /usr/include/features.h 2>&1 | tail -1
time apt-get install -y jq git
