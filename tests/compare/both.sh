#!/bin/bash
# On the test server, as root: run <command> as the agent in one of the two copies, with the environment that T3 Code gives.
# both.sh new|t3 <command>. t3OS gets the PATH that its first boot sets.
P="podman --root /persist/bench/podman/root --runroot /run/bench-podman"; T=/run/current-system/sw/bin
if [ "$1" = new ]; then
  $P exec senorvps-new $T/runuser -u agent -- $T/env XDG_RUNTIME_DIR=/run/user/1000 HOME=/home/agent $T/systemd-run --user --wait --pipe -q --expand-environment=no $T/bash -c "$2"
else
  # From t3os-firstboot, "tool_path"
  h=/home/t3; path="$h/.local/bin:$h/.cargo/bin:$h/go/bin:$h/.local/share/vite-plus/bin:$h/.local/share/pnpm/bin:$h/.bun/bin:$h/.opencode/bin:$h/.vite-plus/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  $P exec senorvps-t3 runuser -u t3 -- env XDG_RUNTIME_DIR=/run/user/1500 HOME=/home/t3 systemd-run --user --wait --pipe -q --expand-environment=no -p LimitNOFILE=65536 -E PATH="$path" -E SHELL=/bin/bash -E LANG=C.UTF-8 bash -c "$2"
fi
