---
name: senorvps-browser-and-screens
description: Headless browser automation with agent-browser or Playwright and interactive desktop login work through the desktop MCP screen tools.
---

# Browser and screens

- Use T3's `preview_*` tools to inspect a running app in T3's live preview panel, `agent-browser` or Playwright (`channel: "chrome"`) for headless CLI automation or testing, and `desktop` MCP (`screen_info` first) for real sign-in screens.

## Headless web work
- Use `agent-browser` for browsing, form filling, page reads, and screenshots. Run `agent-browser skills get core` for its workflow and selectors.
- Use Playwright with Chromium when a script is already written for it. Set `channel: "chrome"`; the browser binary is installed.
- Prefer headless browser tools for pages that need no human login.

## Interactive desktop and logins
- Use the `desktop` MCP tools when a task needs a visible screen, a real login, or the user's attention.
- Call `screen_info` first to see each screen and its state before other desktop actions.
- At a sign-in page, ask the user to sign in on the screen, never in chat. Do not request passwords, codes, or tokens in messages.
- Take a screenshot when reporting visual state or verifying a page.
