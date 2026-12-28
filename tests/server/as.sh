#!/bin/bash
# as.sh <address> <command>: as the agent, started by the service manager that starts T3, so with T3's environment
exec ssh -o BatchMode=yes -o ServerAliveInterval=20 agent@"$1" "systemd-run --user --wait --pipe --quiet --expand-environment=no /run/current-system/sw/bin/bash -c $(printf %q "$2")"
