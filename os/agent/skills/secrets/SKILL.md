---
name: secrets
description: Manage project secrets with secretspec, request missing values through T3 Code request_secret, and keep backup credentials out of server.toml.
---

# Secrets

## Set up the provider once
- A clean home has no provider. Ask the user which provider to use, then run `secretspec config global init --provider <uri> --profile none`. Both flags are required without a TTY. Examples include `onepassword`, `file:/absolute/private/dir`, and `setec://<host>`. To select a provider for one command, pass `--provider <uri>`.
- Keep secret declarations in `secretspec.toml`, which is safe to commit. Secret values stay in the configured provider and never in git, `.env` files, logs, or chat.
- `secretspec init` creates the declarations in `secretspec.toml`. To migrate values from an existing `.env`, use `secretspec import dotenv://.env`.
- Secretspec 0.22.0 enforces an audit access reason for non-interactive and agent runs when the provider requires one. Pass `--reason "<why>"` or set `SECRETSPEC_REASON="<why>"`.
- Inspect missing values without revealing secrets using `secretspec check --no-prompt --reason "<why>"`.
- System backup credentials belong in `/persist/vps/secrets/backup.env`, never in `server.toml`.

## Request missing secrets
- When a required secret is missing, call T3 Code's `request_secret` MCP tool instead of asking the user to paste secrets in chat.
- Use `delivery: "file"` for CLI and project secrets. Use the default `delivery: "secretRef"` for T3 MCP server config passed to `t3_mcp_server_update`.
- Never `cat`, `echo`, `printenv`, or log secret values into context, files, or command arguments.

## Store and run
- Preserve exact bytes, including whitespace and newlines, with `secretspec set --reason "<why>" --from-file - <NAME> < "$SECRET_FILE"`.
- Run commands that need secrets with `secretspec run --reason "<why>" -- <cmd>`, adding `--profile <name>` when the project defines profiles.
