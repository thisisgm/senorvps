# Use secrets without putting them in chat

SeñorVPS ships `secretspec 0.22.0`. Use it to declare the secrets a project needs and load their values into the command that uses them. T3 Code's masked `request_secret` prompts the operator for a missing secret and delivers it to the execution environment.

## Choose a provider

From the account that runs the project, run `secretspec config global init` once and select a provider the operator can access, such as a password manager or an encrypted store. A new account has no default provider. Use `--provider <backend>` on commands that support it to select a backend for one call. Some providers require extra setup, such as a path for the file backend or sign-in for a password manager. Check which options your command accepts with `secretspec <command> --help`.

In non-interactive or agent sessions, provide a short audit reason with `--reason` or `SECRETSPEC_REASON` when accessing secrets. Providers can require it. The reason should describe the task, for example `"Run the integration tests"`. Keep it free of secret values.

## Declare names and migrate existing values

Commit `secretspec.toml` with names, descriptions, and which values are required. Keep values out of the manifest, including profile defaults for sensitive fields. For a new project, put a declaration like this in the repo root:

```toml
[project]
name = "example-app"
revision = "1.0"

[profiles.default]
APP_TOKEN = { description = "Token for the app's upstream API", required = true }
```

If you already have a local `.env`, run `init` to generate declarations from its names, review the manifest, then run `import` to copy the actual values into the configured default provider:

```bash
secretspec init --reason "Declare existing project secrets"
secretspec import --reason "Move existing secrets to the project provider" dotenv://.env
secretspec check --no-prompt --reason "Verify the migrated secrets"
```

Keep the old `.env` out of git while migrating. After verifying the new provider and updating commands that read the file, remove the old local copy if you no longer need it.

## Request a missing value in T3 Code

Check from the project directory first. The command reports missing required names and exits nonzero without prompting or printing values.

```bash
secretspec check --no-prompt --reason "Check the app's required secrets"
```

1. Call T3 Code's `request_secret` for the missing name. Explain what the credential is for and select `delivery: "file"` for shell or project secrets. Have the operator enter the value in the masked prompt.
2. Use the file path from the tool as `SECRET_FILE`. On the environment where the file was delivered, send it to `secretspec` through stdin. Leave shell tracing off and keep the value out of arguments, chat, and logs.
3. Check the manifest again and run the command through `secretspec run`. The child command receives the values in its environment. Keep its output free of credentials.

```bash
secretspec set --reason "Store the app token" APP_TOKEN < "$SECRET_FILE"
secretspec check --no-prompt --reason "Verify the app token is available"
secretspec run --reason "Run the app integration tests" -- npm test
```

For a multiline value or exact file bytes, use `secretspec set --reason "Store the credential" --from-file - APP_TOKEN < "$SECRET_FILE"`. Add `--profile <name>` to `check`, `set`, or `run` when the project uses a separate profile.

For a T3 MCP server credential, use the default `delivery: "secretRef"` and pass the returned reference to `t3_mcp_server_update`. For Tailscale enrollment, use file delivery and give the installer the path with `--tailscale-authkey-file`. Keep deployment credentials on the host that needs them.

## Backup credentials

Set `backup.to` to a repository path or URL without a password, token, or private key. `server.toml` is readable through the Nix store. Use the root-owned file `/persist/vps/secrets/backup.env` (mode `0600`) for restic storage credentials. Use one assignment per line, without `export`. For a REST backend this can include `RESTIC_REST_USERNAME` and `RESTIC_REST_PASSWORD`. For an S3 backend it can include `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`. Enter values through a protected workflow, such as writing a complete env file delivered securely on the VPS:

```bash
sudo install -d -m 0700 /persist/vps/secrets
sudo install -m 0600 -- "$BACKUP_ENV_FILE" /persist/vps/secrets/backup.env
sudo vps-backup
```

The first backup creates `/persist/vps/secrets/backup-key` if it does not exist. This is the restic **encryption password**. Save it and any remote storage credentials in protected off-host storage, then run `sudo vps-ack-backup-key`. The acknowledgement only clears the reminder. Restore needs the encryption password and, for a protected remote repository, the backend credentials. See [restore a lost server](install.md#restore-a-lost-server).
