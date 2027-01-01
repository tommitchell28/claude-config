---
name: browser-work
description: How to do browser work without opening a window on Tom's screen - headless Playwright, page widths and phone emulation, sharing the browser between agents, showing Tom a live page, and the one real window Tom can ask for. Use before any browser task in any project - "take a screenshot", "capture this page at 360, 768 and 1440 px", "check it on mobile", "test it in the browser", "write a Playwright script", "let me watch", "open a real window" - and before the first call to a Playwright MCP tool or a script that launches a browser. NOT for reading a public page's text (fetch it) or for choosing a project's end-to-end test framework.
---

# Browser Work

Every browser you launch is **headless** (it opens no window), because a window takes over Tom's screen while he works on something else. The two exceptions need Tom's word: [A Real Window](#a-real-window), and Claude in Chrome, which works in a visible one.

## Which Browser

| Situation                                                                                                | Use                                      |
| -------------------------------------------------------------------------------------------------------- | ---------------------------------------- |
| The task is a script, another agent may be using the MCP browser, or you cannot tell                     | [Your own script](#your-own-script)      |
| Tom names Claude in Chrome, or agrees to it for a task that needs his signed-in Chrome; never unattended | Claude in Chrome                         |
| Otherwise                                                                                                | The Playwright MCP browser (`browser_*`) |

- The MCP browser is already headless, and starts clean with no saved sign-in.
- After an hour with no tool call it closes, and the next call starts a clean one: sign in again.
- All agents in a session share its current tab, so one agent at a time uses it.
- **A `playwright` server in the project's own `.mcp.json` replaces all of this**, which is how a project keeps a saved sign-in. It has to be headless itself: `--headless --user-data-dir DIR` for a saved profile, or the deployed `--config` plus `--storage-state FILE`. If it is not, use your own script and tell Tom.

## Widths

- **Tablet and desktop widths (768 and up):** resize the page you have.
- **Phone widths (below 768):** make a new context with touch and pixel density, and close it afterwards. Resizing alone gives the width but neither of those.

Do both in one `browser_run_code_unsafe` call, or in [your own script](#your-own-script). Either can save to any absolute path, where `browser_take_screenshot` saves only inside the project.

<!-- prettier-ignore -->
```js
async (page) => {
  const url = "http://localhost:3000/";
  const dir = "/absolute/path/to/captures/";
  const pageWidths = {};
  const capture = async (target, width) => {
    pageWidths[width] = await target.evaluate(() => document.documentElement.scrollWidth);
    await target.screenshot({ path: `${dir}${width}.png`, fullPage: true });
  };
  await page.goto(url);
  for (const width of [768, 1440]) {
    await page.setViewportSize({ width, height: 900 });
    await capture(page, width);
  }
  for (const width of [360, 412]) {
    const phone = await page.context().browser().newContext({
      viewport: { width, height: 844 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true,
    });
    try {
      const phonePage = await phone.newPage();
      await phonePage.goto(url);
      await capture(phonePage, width);
    } finally {
      await phone.close();
    }
  }
  return pageWidths;
}
```

- **No `;` after the last brace:** the tool rejects it as a syntax error.
- **Done when each page width returned equals the width asked for.** A larger one means the page overflows or has no viewport meta tag, and its PNG is too wide: report it.
- **A phone PNG is width × density pixels wide:** 360 at density 3 is 1080. For a 360-pixel file, add `scale: "css"` to `screenshot`.
- **A new context is signed out.** To carry a sign-in over, pass `storageState: await page.context().storageState()` to `newContext`.

## Your Own Script

Work in a new folder of your own, in your scratchpad or from `mktemp -d`, so the project gains no dependency and no stray file. `/path/to/my-folder` stands for it below.

```bash
npm install --prefix /path/to/my-folder playwright
```

Save the script **in that folder**, as imports resolve from the script's own location, and run it with `node /path/to/my-folder/capture.mjs`:

```js
import { chromium } from "playwright";

const work = async (page) => {
  // your steps, or the function under Widths pasted whole in place of this one
};

const browser = await chromium.launch({ channel: "chrome", headless: true });
try {
  console.log(await work(await browser.newPage()));
} finally {
  await browser.close();
}
```

`channel: "chrome"` uses the installed Chrome, so no browser is downloaded.

## CDP Emulation in an Existing Script

Some scripts emulate a phone through CDP (the Chrome DevTools Protocol) with `Emulation.setDeviceMetricsOverride`. Prefer a phone context, as under [Widths](#widths). Where the script has to stay as it is:

- **Read the width back after the screenshot**, not only before: a cancelled emulation reads 412 before it and the desktop width after, and the capture is desktop-wide.
- **Give the page no fixed viewport**, which is what cancels it:
  - In a script, use `newContext({ viewport: null })`.
  - In the MCP browser, use a new tab: `browser_resize` and `setViewportSize` fix the viewport of the tab they ran in.
- **Expect density 1:** the screenshot resets it, so the PNG is 412 pixels wide.
  - Sending the same override again changes nothing until you send `Emulation.clearDeviceMetricsOverride`.

## Letting Tom Watch

1. Open the page first, so there is something to show.
2. Run this with `run_in_background`. It prints `Listening on http://localhost:PORT`:

   ```bash
   npx -p @playwright/mcp@latest playwright cli show --port 0
   ```

   If it prints `Dashboard is running pid=N` instead, another session started the one dashboard all sessions share. Use that one, and find its port:

   ```bash
   lsof -Pan -p N -iTCP -sTCP:LISTEN
   ```

3. Run `sleep 30` with `run_in_background`, then **end your turn with the link**. Text between tool calls may not reach Tom, and a turn's last message does:

   > Watch live at http://localhost:PORT: pick "PAGE TITLE" (PAGE ADDRESS) in the list, which can take half a minute to load. I start in 30 seconds.

4. The end of the `sleep` brings you back: now do the work. Keep the page and the dashboard up until Tom has finished.
5. **Stop the dashboard only if this session started it**, once Tom has finished and confirms that no other session's page is being watched through it. `kill` the one process id this prints, as killing `npx` leaves the dashboard running:

   ```bash
   lsof -ti tcp:PORT -sTCP:LISTEN
   ```

The dashboard shows the MCP browser without further work. It shows a script's browser only if the script calls `await browser.bind("a-name")` after launch.

## A Real Window

Only when Tom asks. **Offer** one, and wait for the answer, when:

- a passkey or system prompt needs Tom to respond;
- motion or 3D has to be judged, as headless Chrome draws WebGL in software;
- a public site blocks headless browsers, which say `HeadlessChrome` in their user agent.

In an unattended run, report the need instead.

One window serves the whole job: `window.mjs` holds it open, and `step.mjs` connects to it for each later step. Save both in the folder from [Your Own Script](#your-own-script).

`window.mjs`, run with `run_in_background` as `node /path/to/my-folder/window.mjs URL`:

```js
import { chromium } from "playwright";
import { writeFileSync } from "node:fs";

const browser = await chromium.launch({ channel: "chrome", headless: false });
const { endpoint } = await browser.bind("real-window");
writeFileSync(new URL("endpoint.txt", import.meta.url), endpoint);
const page = await browser.newPage({ viewport: null });
console.log(`window open, pid ${process.pid}`);
await page.goto(process.argv[2]).catch((error) => console.error(error.message));
await page.waitForEvent("close", { timeout: 0 });
await browser.close();
```

`step.mjs`, edited and run again for each step:

```js
import { chromium } from "playwright";
import { readFileSync } from "node:fs";

const endpoint = readFileSync(new URL("endpoint.txt", import.meta.url), "utf8");
const browser = await chromium.connect(endpoint);
const page = browser.contexts()[0].pages()[0];
// the step: page.goto, page.click, page.screenshot
await browser.close(); // disconnects; the window stays
```

- **If the first load fails, the window stays open:** the error is printed, and a step can load the page again.
- **Stay in that page.** `browser.newContext()` or `browser.newPage()` opens a second window.
- **Close it when the work is done:** run a step that calls `await page.close()`, or stop the process id that `window.mjs` printed.
