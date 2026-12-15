// SPDX-License-Identifier: Apache-2.0
// Chromium check of the published guides (MARKET-DOC-025 to 027): run by
// `make docs-browser` after `make docs`. It serves build/docs/site on
// loopback and, as a reader would:
//   * moves from the landing page to a guide by keyboard (skip link first);
//   * in every guide, compares the DOM text of each highlighted Ada example
//     with its fence in docs/<id>.md, focuses the example, selects all of it
//     and requires the selection to be exactly that text;
//   * requires every highlighted token class to keep a WCAG AA contrast of
//     4.5:1 against the example background in the light and dark schemes;
//   * follows an example's API link to its declaration and returns with Back;
//   * requires a narrow (375 px) page not to scroll sideways: wide examples
//     and tables scroll inside themselves;
//   * fails on a console error, a page error or any request that leaves
//     the loopback server.
// Playwright comes from web/frontend (npm ci there), or PLAYWRIGHT_MODULE.
import { createServer } from "node:http";
import { readFileSync, readdirSync, existsSync, statSync } from "node:fs";
import { createRequire } from "node:module";
import { join, resolve, extname, sep } from "node:path";

const root = resolve(new URL("../../..", import.meta.url).pathname);
const site = resolve(process.argv[2] ?? join(root, "build/docs/site"));
const moduleDir = process.env.PLAYWRIGHT_MODULE
  ?? join(root, "web/frontend/node_modules/@playwright/test");
const { chromium } = createRequire(join(root, "package.json"))(moduleDir);

const types = { ".html": "text/html; charset=utf-8", ".css": "text/css", ".js": "text/javascript",
  ".json": "application/json" };
const server = createServer((request, response) => {
  const path = decodeURIComponent(new URL(request.url, "http://x").pathname);
  const file = resolve(site, "." + path);
  if (!(file === site || file.startsWith(site + sep)) || !existsSync(file) || !statSync(file).isFile()) {
    response.writeHead(404).end();
    return;
  }
  response.writeHead(200, { "content-type": types[extname(file)] ?? "application/octet-stream" });
  response.end(readFileSync(file));
});
await new Promise((ready) => server.listen(0, "127.0.0.1", ready));
const origin = `http://127.0.0.1:${server.address().port}`;

const failures = [];
const fail = (message) => { failures.push(message); };
const guides = readdirSync(join(site, "guides")).filter((n) => n.endsWith(".html"))
  .map((n) => n.replace(/\.html$/, "")).sort();
// The fences docs-check matched: ```ada ... ``` at the start of a line.
const fences = (id) => [...readFileSync(join(root, "docs", `${id}.md`), "utf8")
  .matchAll(/^```ada\n([\s\S]*?)^```$/gm)].map((m) => m[1]);

const browser = await chromium.launch();
async function newPage(options = {}) {
  const context = await browser.newContext(options);
  await context.route("**/*", (route) => {
    const url = route.request().url();
    if (url.startsWith(origin + "/")) return route.continue();
    fail(`request left the loopback site: ${url}`);
    return route.abort();
  });
  const page = await context.newPage();
  page.on("console", (m) => { if (m.type() === "error") fail(`console error on ${page.url()}: ${m.text()}`); });
  page.on("pageerror", (e) => fail(`page error on ${page.url()}: ${e.message}`));
  return page;
}

// Lowest contrast of each token class against its example's background.
const contrasts = (page) => page.evaluate(() => {
  const rgb = (text) => text.match(/[\d.]+/g).map(Number);
  const luminance = ([r, g, b]) => [r, g, b].map((v) => {
    const c = v / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  }).reduce((sum, c, i) => sum + c * [0.2126, 0.7152, 0.0722][i], 0);
  const background = (element) => {
    for (let e = element; e; e = e.parentElement) {
      const value = rgb(getComputedStyle(e).backgroundColor);
      if (value.length < 4 || value[3] > 0) return value.slice(0, 3);
    }
    return [255, 255, 255];
  };
  const lowest = {};
  for (const block of document.querySelectorAll("pre.ada-example")) {
    const behind = luminance(background(block));
    for (const token of block.querySelectorAll("code, code span[class], code a")) {
      if (!token.textContent.trim()) continue;
      const own = luminance(rgb(getComputedStyle(token).color));
      const ratio = (Math.max(own, behind) + 0.05) / (Math.min(own, behind) + 0.05);
      const name = token.className || token.tagName.toLowerCase();
      lowest[name] = Math.min(lowest[name] ?? Infinity, ratio);
    }
  }
  return lowest;
});

let blocks = 0, lines = 0, followed = 0;
try {
  // 1. Landing page to a guide by keyboard; the skip link comes first.
  const page = await newPage();
  await page.goto(`${origin}/index.html`);
  await page.keyboard.press("Tab");
  const first = await page.evaluate(() => document.activeElement?.getAttribute("href"));
  if (first !== "#main-content") fail(`the first Tab stop on the landing page is ${first}, not the skip link`);
  await page.keyboard.press("Enter");
  await page.locator('main a[href="guides/indicators.html"]').first().focus();
  await page.keyboard.press("Enter");
  await page.waitForURL(/\/guides\/indicators\.html$/);
  await page.locator("h1", { hasText: "Indicators" }).waitFor();

  // 2. Every guide: example text, focus and selection.
  for (const id of guides) {
    await page.goto(`${origin}/guides/${id}.html`);
    const expected = fences(id);
    const found = await page.locator("pre.ada-example").count();
    if (found !== expected.length) fail(`${id}: ${found} highlighted examples for ${expected.length} Ada fences`);
    for (let n = 0; n < Math.min(found, expected.length); n += 1) {
      const block = page.locator("pre.ada-example").nth(n);
      const state = await block.evaluate((pre) => {
        pre.focus();
        const range = document.createRange();
        range.selectNodeContents(pre.querySelector("code"));
        const selection = getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        return { text: pre.querySelector("code").textContent, focused: document.activeElement === pre,
          selected: selection.toString() };
      });
      blocks += 1;
      lines += expected[n].split("\n").length - 1;
      if (state.text !== expected[n]) fail(`${id}: example ${n + 1} text differs from its fence`);
      if (!state.focused) fail(`${id}: example ${n + 1} cannot take keyboard focus`);
      if (state.selected !== expected[n]) fail(`${id}: selecting example ${n + 1} does not copy its fence`);
    }
  }

  // 3. Highlighting is legible in both schemes.
  for (const scheme of ["light", "dark"]) {
    const themed = await newPage({ colorScheme: scheme });
    const worst = {};
    for (const id of guides) {
      await themed.goto(`${origin}/guides/${id}.html`);
      for (const [name, ratio] of Object.entries(await contrasts(themed))) {
        worst[name] = Math.min(worst[name] ?? Infinity, ratio);
      }
    }
    for (const required of ["language-ada", "ada-keyword", "ada-comment", "ada-string", "ada-number", "ada-api-reference"]) {
      if (!(required in worst)) fail(`${scheme}: no ${required} token found in the examples`);
    }
    for (const [name, ratio] of Object.entries(worst)) {
      if (ratio < 4.5) fail(`${scheme}: ${name} contrast ${ratio.toFixed(2)} is below 4.5:1`);
    }
    await themed.context().close();
  }

  // 4. Each guide's first example API link opens its declaration; Back returns.
  for (const id of guides) {
    await page.goto(`${origin}/guides/${id}.html`);
    const link = page.locator("pre.ada-example a.ada-api-reference").first();
    if (!(await link.count())) continue;
    const name = (await link.textContent()).split(".").pop();
    await link.click();
    await page.waitForURL(/\/api\/[0-9a-f]{64}\.html#[0-9a-f]+$/);
    const target = await page.evaluate(() => {
      const t = document.querySelector(":target");
      const box = t?.getBoundingClientRect();
      return t && { text: t.textContent.trim(), visible: box.top >= 0 && box.top < window.innerHeight };
    });
    if (!target || target.text !== name || !target.visible) fail(`${id}: link ${name} opened ${JSON.stringify(target)}`);
    await page.goBack();
    await page.waitForURL(new RegExp(`/guides/${id}\\.html$`));
    followed += 1;
  }
  if (!followed) fail("no example has an API link to follow");

  // 5. A narrow page scrolls examples and tables, not the page.
  const narrow = await newPage({ viewport: { width: 375, height: 800 } });
  for (const id of ["index", ...guides.map((g) => `guides/${g}`)]) {
    await narrow.goto(`${origin}/${id}.html`);
    const overflow = await narrow.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
    if (overflow > 1) fail(`${id}: a 375 px page scrolls sideways by ${overflow} px`);
  }
} catch (error) {
  fail(`browser check stopped: ${error.stack ?? error}`);
} finally {
  await browser.close();
  server.close();
}

if (failures.length) {
  console.error("docs-browser: guide check failed:\n  " + failures.join("\n  "));
  process.exit(1);
}
console.log(`docs-browser: ${guides.length} guides: ${blocks} highlighted examples (${lines} lines) ` +
  `match their fences, take focus and copy exactly; light and dark contrast of at least 4.5:1; ` +
  `${followed} example API links followed; no sideways scrolling at 375 px; no request left loopback`);
