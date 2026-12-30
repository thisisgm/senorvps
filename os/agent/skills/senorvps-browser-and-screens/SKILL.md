---
name: senorvps-browser-and-screens
description: Headless browser automation with agent-browser or Playwright and interactive desktop login work through the desktop MCP screen tools.
---

# Browser and screens

- Use T3's `preview_*` tools to inspect a running app in T3's live preview panel, `agent-browser` or Playwright (`channel: "chrome"`) for headless CLI automation or testing, and `desktop` MCP (`screen_info` first) for real sign-in screens.

## Headless web work
- Use `agent-browser` for browsing, form filling, page reads, and screenshots. Core workflow: `agent-browser open <url>`, `agent-browser get title`, `agent-browser snapshot -i`, `agent-browser click/fill`, `agent-browser screenshot <path>`, `agent-browser close`. Use `agent-browser --help` only if an uncommon subcommand is needed.
- For fast HTML, PDF or Office to Markdown without JS, use `fcb scrape <url> --markdown` (also `crawl`, `map`; public pages only, unaudited TLS; default `FIRECRAWL_CLOUD=auto` retries failed public URLs via Firecrawl Cloud; use `FIRECRAWL_CLOUD=off` for tokenized URLs or strictly local runs). Use `agent-browser` or Playwright (`channel: "chrome"`) for JS-rendered pages, forms, and screenshots.
- Without a harness session ID, pass `--session <unique-task-id>` on every `agent-browser` command. Reuse the same ID for the task so concurrent shells have separate sessions.
- Use Playwright with Chromium when a script is already written for it. Set `channel: "chrome"`. Automatic Chromium and apt package table provisioning are available on x86_64. On ARM64, install a compatible browser separately.
- Prefer headless browser tools for pages that need no human login.

## Interactive desktop and logins
- Use the `desktop` MCP tools when a task needs a visible screen, a real login, or the user's attention.
- Call `screen_info` first to see each screen and its state before other desktop actions.
- At a sign-in page, ask the user to sign in on the screen, never in chat. Do not request passwords, codes, or tokens in messages.
- Take a screenshot when reporting visual state or verifying a page.
