# Tool choices

A tool replaces the usual one only if it is faster or more useful in our tests and gives the same answers.
The original selection tests ran on 2026-12-27 against t3OS 0.0.8, in a container limited to 6 cores on a 12-core x86-64 server. Times are medians. The scripts are in `tests/tools` and `tests/blood`.

## In the system now

| Tool | Job | Result |
| --- | --- | --- |
| agent-browser 0.45.1 (Apache-2.0) | Agent drives a web page | Fills a form right, two agents at once each in their own browser, closes itself when idle. Reads a page as 284 to 17,346 characters of buttons and fields |
| fcb 0.5.0 (AGPL-3.0) | HTML, PDF and Office to Markdown, crawl, map | CLI only instead of default MCP: `fcb mcp` `tools/list` is 41-50 KB, about 10-12k tokens. Pre-alpha Blood, TLS 1.3, public pages only, unaudited TLS. No JS rendering. Default `FIRECRAWL_CLOUD=auto` supports `fcb login`, `fcb search`, and blocked-page fallback while keeping private addresses local; `FIRECRAWL_CLOUD=off` disables Cloud. Measured 2026-12-30 on x86_64 Linux: 0.5 ms startup, 1.3 ms local HTML to Markdown, 2.6 ms local PDF to Markdown, ~20 ms 100-page local crawl, 9.2 MiB idle RSS |
| kache 2.6.1 (Apache-2.0) | Rust builds | Reduced build time from 4.2 s to 0.3 s in a new copy of the same project. Editing the main program added about 0.1 s. All tested changes built correctly. |
| mold (MIT) | Linking | On hand, not the default. 300-file C++ program: 276 ms to 42 ms. Fails with linker scripts and `-b binary`. No gain for Rust, which already uses LLD |
| Blood 0.0.25: jq, fd, sort, diff, wc | Same names as usual | jq 221 to 14 ms, diff 154 to 9, wc 54 to 4, sort 46 to 11, fd 8.3 to 3.5 |
| t3OS screens 0.0.8 | Private screens | Proven live in Releases 31 and 32. |
| sccache | Optional build cache | Preinstalled since Release 31. kache remains the default `RUSTC_WRAPPER`. |

- jq has a guard (`os/pkgs/jq-guard.c`): programs with dates, or loaded from a file, go to the usual jq, because Blood prints a wrong time zone offset (anomalyco/blood #3282).
- kache would delete build folders whose source is gone. That is off: a service may still run a program from there.
- agent-browser is not the nixpkgs one: 0.41.1 says "Done" and leaves a date field empty.

## Taken out in the 2026-12-27 tests

| Tool | Why |
| --- | --- |
| Blood `sed` | `(sed 1q; cat) < file` loses the rest of the file without an error |
| Blood `rg` | Level with ripgrep on searches, and `--vimgrep -U -r` prints the wrong text |

## Tools skipped in the 2026-12-27 tests

| Tool | Why not |
| --- | --- |
| Blood Browser 0.1.10 | Very fast (small page 8 ms, Chrome 134) and read 7 real pages with the same text as Chrome, give or take a word. But typing 12.99 submits 99, text over `maxlength` disappears, and two tabs lose each other's data. All without an error. Look again when upstream #411, #442 and #444 are closed |
| Cua Driver 0.87.0 | Works: reads and fills a desktop window by name, one screen per agent. In a Chrome window it read the page but refused to type in the background. Adds 9,000 characters to each chat beside the screen tool we have. Worth building into our own screen tool later |
| sccache 0.23.0 as the default Rust cache | Second build 2.6 s, kache 0.2 s |
| scc, blood-loc | Same counts as tokei. scc 36 ms, tokei 46, blood-loc 56: not worth another name |
| ripgrep 16.0.0 for speed | Slower than 15.2 in this test. Release 19 pinned 16.0.0. |

## Tools deferred as of 2026-12-27

| Tool | Replaces | Why not |
| --- | --- | --- |
| bit | git | Its makers warn that `gc` can lose old stashes |
| bh | gh | 353 of 400 compared cases matched |
| burl | curl | "Early work". Its built-in TLS needs a new build for each security fix |
| bsqlite | sqlite3 | Bulk deletes up to 123 times slower, and SQL features are missing |
| gush, bpip | npm, pip | Days old. pnpm, bun and uv are already fast |
| Lightpanda | Headless Chrome | No pixel layout, so no real screenshots. AGPL-3.0 |
| Kitesurf (Apache-2.0) | Playwright + Chrome | Cloudflare warns not to open untrusted sites with local Kitesurf because `workerd` is not a hardened sandbox, even in Docker. Local Docker holds ~350 MiB idle and ~550 MiB active versus Playwright + Chrome 242 MB active and 0 MB idle. Container and Bazel-only packaging, no standalone Linux binary. Already usable on demand via `podman run` for trusted localhost e2e tests or over CDP against a Cloudflare Workers deployment |

## Tool versions and benchmarks in Release 19

Since Release 17, selected tools have used upstream releases pinned by checksum in `os/pkgs/newest.json`. `host/newest.sh` refreshes the pins.
Release 19 pinned ripgrep 16.0.0, yq 4.55.1, kache 2.6.1, ast-grep 0.51.4, delta 0.25.0, just 1.60.0, lazygit 0.69.0,
Compose 5.8.1, ShellCheck 0.12.0, uv 0.14.0, mold 3.1.0, pnpm 12.31.0, gh 2.108.0, crun 1.32, and Bun 1.5.0. It built Git 2.98.0 from source
and kept the nixpkgs versions of ffmpeg (9.0.2), ImageMagick (7.1.2-36), libvips (8.18.7), and tmux (3.8).

Median ms, scripts `field4.py` and `field5.py`, ours in **bold**.

| Job | Result | Decision |
| --- | --- | --- |
| JSON, count | **Blood jq 287**, qj 0.3.0 287, succinctly 0.8.0 363, jaq 905, jq 965 | Tie for first |
| JSON, group and sort | **Blood jq 226**, succinctly 530, qj 547, jaq 791, jq 1617 | First |
| JSON, print all | **Blood jq 164**, qj 249, succinctly 440, jq 1361 | First |
| YAML, T3's lock file | succinctly 22, **yq 144** | Second. succinctly printed other text than yq for 2 of 712 values in 260 real files (comments only) and for one merge of two files, so it is not a drop-in yet |
| Link 200 C++ files | **mold 3.1.0 104**, wild 0.11.0 125, mold 3.0.0 132 | First since mold 3.1.0 |
| Search code | **ripgrep 16.0.0 201**, ripgrep 15.2 184, ugrep 299 | Second |
| `git status`, T3's code | **Git 2.98.0 195**, gitoxide 0.62 207 | First |
| `git status`, 40,000 files | 325 without, **158 with `core.untrackedCache`** | On for everyone |
| Count code lines | **tokei 574**, scc 4.1 937 | First |
| npm packages, stored | **Bun 1.5.0 473, pnpm 12.31 855** (12.9: 1815) | First |
| Shrink a 24 megapixel photo | **libvips 294**, GraphicsMagick 535, ImageMagick 849 | libvips added beside ImageMagick, and agents are told |

## Browser tests on 2026-12-27

One agent job, fresh browser each time: open an app, read 2,000 items, fill and send a form, take a screenshot (`flows.mjs`).

| Setup | Time | Memory | What the form really sent |
| --- | --- | --- | --- |
| Playwright 1.66.1, Chrome | 580 ms | 242 MB | right |
| Playwright, Obscura 0.3.0 | 335 ms | 49 MB | right |
| Bloodwright alpha.1, Blood Browser 0.1.10 | 408 ms | 43 MB | **wrong: 12.99 became 99** |
| Playwright, Blood Browser | 446 ms | 42 MB | **wrong: 12.99 became 99** |

- Bloodwright with Chrome was measured in another run, on a busy server: 1287 ms and 218 MB against 1371 ms and 233 MB for plain Playwright.
- Eleven real websites: Chrome and Blood Browser opened all 11, Obscura 9 (not excalidraw.com and todomvc.com). Three browsers ran at once, so those times are not compared.
- Decision: Chrome stays. Blood Browser changes what an agent types, and its makers say it has had no security audit. Obscura is the one to test again.

## Every category against its rivals, release 15

Measured on the rented 4-core server, release 15, warm, median of 3 to 9 runs. "Same" means the output is identical to the usual tool's.
Scripts: `tests/tools/field.py`, `field2.sh`, `field3.sh`. Ours is in **bold**.

| Job | Result, ms | Verdict |
| --- | --- | --- |
| JSON, 200,000 items | **Blood jq 330**, jaq 905, gojq 1002, jq 1191 | First, same |
| Sort 1m lines | **Blood 63**, uutils 290, coreutils 662 | First, same |
| Count words, 1m lines | **Blood 19**, coreutils 72, uutils 86 (other spacing) | First, same |
| Compare two files, 1m lines | **Blood 30**, diffutils 722 | First, same |
| Find files | **Blood fd 16**, fd 27, bfs 62, find 205 | First, same |
| Search text in code | **ripgrep 217**, ugrep 290, grep 830 | First, same |
| Replace text, 1m lines | **sed 413**, perl 658, sd 1189 | First. sd stays for its simpler patterns, not for speed |
| YAML | **yq 132**, dasel 165. jaq 47 | jaq is faster, but gave another answer than yq on the same file and is not a drop-in. yq stays |
| Compress and unpack | **zstd 241**, pigz 356, gzip 1010 | zstd first. pigz added in release 16 for `.gz` |
| Link 400 C++ files | wild 196, **mold 230**, lld 335, gold 1102, the usual 1788 | mold second by 34 ms. The usual one stays the default, because mold fails with linker scripts |
| Compile again, C++ | ccache 278, sccache 361, no cache 19,939 | Release 15 shipped without either cache because they slowed the first build by 16 to 27%. Rust used kache. |
| Install npm packages, warm | **bun 135, pnpm 345**, yarn 1536, npm 3393 | First |
| Install Python packages, warm | **uv 349**, pip 8060 | First |
| JavaScript start | **bun 14**, deno 41, **Node 24 45**, Node 26 54 | First. The official Node programs, not the nixpkgs ones |
| JavaScript CPU | **bun 772**, deno 2107, Node 26 2171, Node 24 2432 | New servers get Node 26 from release 16 on: the newest long-term version, 11% faster here |
| Start a container | **Podman with crun 176**, youki 216, runc 402 | First |
| Podman or Docker, both without root | **Podman 181**, Docker 29 408 | First. Docker's daemons also hold 175 MB when idle, Podman none |
| Backup, first / again / restore / size | **restic 2539 / 1059 / 2497 / 81 MB**, rustic 3680 / 1003 / 1626 / 80, kopia 1891 / 659 / 5864 / 233, borg 5039 / 2065 / 5585 / 113 | No program wins all four. All restore the same files. restic stays |

Chosen without a speed test, because speed is not what decides: tmux, btop, just, lazygit, delta, direnv, shellcheck, gdb, ffmpeg, yt-dlp, ImageMagick.

## Whole system

Built and started since then. Tests of the whole system are in `server-test.md`, tasks and speed next to t3OS in `comparison.md`.
