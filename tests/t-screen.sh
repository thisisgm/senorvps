#!/bin/bash
# two sessions at once: each gets its own screen and browser
python3 /s/new/t-screen.py sess-one & python3 /s/new/t-screen.py sess-two & wait
agent-screen list; for i in $(seq 5); do systemctl --user show agent-screen-$i.slice -p MemoryMax -p MemoryCurrent --value 2>/dev/null | tr '\n' ' '; done; echo
claude --version; jq -c .mcpServers ~/.claude.json; codex --version; codex mcp list 2>&1 | head -5; systemctl --user --failed --no-legend
