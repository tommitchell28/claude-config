---
name: use
description: Opens, tests and captures web pages in a browser without taking over the screen. Use for any browser task - screenshots, checking a page at phone or desktop widths, browser scripts, showing the user a page live, or opening a real window.
---

# Using a Browser

A browser window takes over the user's screen while they work on something else, so **launch every browser headless**, scripts included. The one exception is [a real window](#a-real-window) the user asked for.

- **Use the project's own browser tool.** Where it has none, use [Playwright](#playwright).
- **One agent at a time uses a shared browser,** such as an MCP server's, because agents in a session share its current tab. If another agent may be using it, run a script with a browser of its own.
- **Capture phone widths with phone emulation** (viewport, pixel density and touch) in a context of its own. Resizing a desktop page changes only the width.
- **Compare the page's `scrollWidth` with the width asked for.** If it is larger, the page overflows and its capture is too wide: report it.

## A Real Window

Open one only when the user asks. Offer one, and wait for the answer, when a passkey or system prompt needs them, when motion or 3D has to be judged, or when a site blocks headless browsers. In an unattended run, report the need instead.

**One window serves the whole job.** Have a background process hold it open, even if a page fails to load, and connect to it for each later step.

## Playwright

- The MCP server's `browser_*` tools are already headless. Their browser starts signed out, and closes after an hour without a call.
- A project that needs a saved sign-in defines its own `playwright` server in its `.mcp.json`, which has to be headless too.
- For a script in a project without Playwright, install it in a temporary folder and launch the installed Chrome with `channel: "chrome"`.
- To reuse a window, `browser.bind("name")` returns an `endpoint` that a later script passes to `chromium.connect()`.

### Showing a Page Live

This needs Playwright. With another tool, say so and offer a real window.

1. Open the page, then run this in the background. It prints `Listening on http://localhost:PORT`:

   ```bash
   npx -p @playwright/mcp@latest playwright cli show --port 0
   ```

   All sessions share one dashboard. If it prints `Dashboard is running pid=N`, find the port with `lsof -Pan -p N -iTCP -sTCP:LISTEN`.

2. Run `sleep 30` in the background, then **end your turn with the link** and the title of the page to pick. Text between tool calls may not reach the user. The end of the `sleep` brings you back to do the work.
3. Once the user has finished, stop the dashboard if this session started it: `kill` the process id from `lsof -ti tcp:PORT -sTCP:LISTEN`. Killing `npx` leaves it running.

A script's own browser appears in the dashboard only after `browser.bind("name")`.
