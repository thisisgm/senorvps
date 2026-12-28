# SeñorVPS

One declared Nix system for a rented server that runs T3 Code. The agents on it see an ordinary Linux machine.

- `flake.nix` and `flake.lock` are at the root and pin every version. `server.toml` sits beside them and holds the few choices that a person makes. `os/` is the system.
- `os/agent-root.nix` gives the agent its own `/usr`, `/opt`, `/srv`, `/var/www` and service folder. The rest of the server never reads them.
- `os/agent/apt.sh` is `apt`. It looks names up in a table made from Ubuntu's own file lists (`apt-tables/gen-apt.py`), never by guessing, and checks each install.
- `os/options.nix` lists every setting with its type. `os/pkgs/` holds the programs that are newer or faster than Nix's own.
- `os/pkgs/blood.nix` puts faster versions of jq, fd, sort, diff and wc in agent shells only. awk, sed and rg stay the usual ones. Every tool choice and its test is in `docs/tools.md`.
- `os/screens.nix` gives each agent session its own screen with a browser. The code is t3OS's, MIT licence, pinned and patched by `os/pkgs/screens-patch.py`.
- `os/care.nix` does updates, trial boots, going back, and backups.
- `host/` holds the installer, release and restore scripts. `docs/server-test.md` has the test on a real rented server, `docs/comparison.md` the tasks and speed next to t3OS.
- `os/test.nix` starts the system in a container and tests it: `nix flake check`. `tests/` has the longer tests for a real server.
- `docs/nix-way.md` says where this follows Nix's own ways, and where it does not and why.
- [CONTRIBUTING.md](CONTRIBUTING.md) describes building, formatting, testing and releasing.

## Make the tables again

`apt-tables/` needs Ubuntu 26.04's `Contents-amd64` and `Packages` lists. `tables.sh <folder>` then writes the tables in `os/tables/`.

## Known limits

- An agent that runs through a live update keeps the `/etc` it started with until its session restarts. The clean-up keeps those files.
- `apt` never compiles. If Nix has no ready copy, it takes Ubuntu's file, checks its hash and unpacks it for the agent. Install scripts inside a `.deb` do not run.
- Kernel modules and drivers cannot be installed by an agent.

## Support

If this saved you an afternoon, you can
[sponsor me on GitHub](https://github.com/sponsors/thisisgm) or
[buy me a coffee](https://buymeacoffee.com/thisisgm).

## Licence

MIT, see [LICENSE](LICENSE).
