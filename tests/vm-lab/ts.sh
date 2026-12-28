#!/bin/bash
# ts.sh <tailnet-ip> <user> <cmd>: SSH from the "laptop" over the private network
ip=$1 u=$2; shift 2
exec podman exec -i nixstead-nix sh -c 'exec /opt/ssh/bin/ssh -i /tmp/key -o BatchMode=yes -o ConnectTimeout=20 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/s/run/known -o LogLevel=ERROR -o ProxyCommand="/opt/ts/bin/tailscale --socket=/ts/sock nc %h %p" "$@"' - $u@$ip "$@"
