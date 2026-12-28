#!/bin/bash
# as.sh <cmd>: in the container, as agent, started by the same service manager that starts T3 (so with T3's environment)
exec podman exec -i --user agent -e HOME=/home/agent -e USER=agent -e XDG_RUNTIME_DIR=/run/user/1000 -e DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus senorvps-cont /run/current-system/sw/bin/systemd-run --user --wait --pipe --quiet /run/current-system/sw/bin/bash -c "$1"
