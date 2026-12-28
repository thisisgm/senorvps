#!/bin/bash
# providers-old.sh: as the agent, installs an older version of each T3 provider with its maker's own installer, so that T3 has something to update
mkdir -p ~/log; cd "$(mktemp -d)" || exit 1
i(){ n=$1; shift; timeout 100 bash -c "$*" > ~/log/old-$n 2>&1; echo "$n rc=$? $(tail -n 1 ~/log/old-$n | cut -c1-140)"; }
i claude 'claude install 2.1.350 && claude --version' &
i codex 'curl -fsSL https://chatgpt.com/codex/install.sh -o codex.sh; grep -nE "release|VERSION" codex.sh | head -12; CODEX_NON_INTERACTIVE=1 sh codex.sh --release 0.179.0 && codex --version' &
i opencode 'curl -fsSL https://opencode.ai/install | bash -s -- --version 2.6.5; opencode --version' &
i pi 'npm install -g --ignore-scripts @earendil-works/pi-coding-agent@1.11.0; pi --version' &
i copilot 'npm install -g @github/copilot@1.0.127; copilot --version' &
i fx 'curl -fsSL https://fx.sh/setup.sh -o fx.sh; grep -nE "VERSION|version" fx.sh | head -12; bash fx.sh; fx --version' &
i kiro 'curl -fsSL https://cli.kiro.dev/install | bash; kiro-cli --version' &
i agy 'curl -fsSL https://antigravity.google/cli/install.sh -o agy.sh; grep -nE "VERSION|version" agy.sh | head; bash agy.sh; agy --version' &
i muse 'curl -fsSL https://dev.meta.ai/install.sh -o muse.sh; bash muse.sh; muse --version' &
wait
