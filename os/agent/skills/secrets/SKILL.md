---
name: secrets
description: Manage project secrets with secretspec, request missing values through T3 Code request_secret, and keep backup credentials out of server.toml.
---

# Secrets

## Declare and inspect
- Keep secret declarations in `secretspec.toml`, which is safe to commit. Secret values stay in the configured provider and never in git, `.env` files, logs, or chat.
- Inspect what a project needs without revealing values with `secretspec check`. To migrate an existing `.env`, use `secretspec init`.
- System backup credentials belong in `/persist/vps/secrets/backup.env`, never in `server.toml`.

## Request missing secrets
- When a required secret is missing, call T3 Code's `request_secret` MCP tool instead of asking the user to paste secrets in chat.
- Use `delivery: "file"` for CLI and project secrets. Use the default `delivery: "secretRef"` for T3 MCP server config passed to `t3_mcp_server_update`.
- Never `cat`, `echo`, `printenv`, or log secret values into context, files, or command arguments.

## Store and run
- Store a secret delivered as a file directly into `secretspec` without reading it into context, for example `secretspec set <NAME> < "$SECRET_FILE"`, or write it to the configured provider.
- Run commands that need secrets with `secretspec run -- <cmd>`, adding `--profile <name>` when the project defines profiles.
