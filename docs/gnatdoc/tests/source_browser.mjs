// SPDX-License-Identifier: Apache-2.0
// Chromium check of Ada source browsing (MARKET-DOC-021A/B): run by
// `make docs-browser` after `make docs`. It serves build/docs/site on
// loopback and, as a reader would:
//   * opens the API index, picks a package in its frame and follows "View
//     source" / "View specification" (and in schema 2 "View body" and the
//     "Corresponding operations" list) out of the frame to the line anchor,
//     then returns with the browser's Back button;
//   * follows every source link of every package page and requires its
//     target line to exist and be the active :target;
//   * compares the DOM text of every source page's code element with the
//     file in the repository, byte for byte after UTF-8 decoding;
//   * follows each source page's "Back to API documentation" link to the
//     reference page of its own package;
//   * opens a source page with JavaScript disabled;
//   * searches the documentation, which must still find packages;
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
const evidence = JSON.parse(readFileSync(join(site, "api/presentation.json"), "utf8")).source_view;
if (!evidence) {
  console.log("docs-browser: source browsing is disabled; nothing to check");
  server.close();
  process.exit(0);
}
const schema = evidence.schema_version;
const specText = schema === 1 ? "View source" : "View specification";
const pages = readdirSync(join(site, "api/source"), { recursive: true })
  .filter((p) => p.endsWith(".html")).map((p) => p.split(sep).join("/").replace(/\.html$/, "")).sort();
const sources = pages.filter((p) => p.endsWith(".ads"));
const bodies = pages.filter((p) => p.endsWith(".adb"));
if (sources.length !== evidence.files.length || (schema === 1 && bodies.length)) {
  fail(`source pages ${pages} differ from the publication manifest`);
}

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
async function targetLine(page) {
  return page.evaluate(() => {
    const t = document.querySelector(":target");
    if (!t) return null;
    const box = t.getBoundingClientRect();
    return { id: t.id, text: t.textContent, visible: box.top >= 0 && box.top < window.innerHeight };
  });
}
// Runs check(page, item) for every item on a few browser pages at a time.
async function shared(items, check) {
  const queue = [...items];
  await Promise.all(Array.from({ length: 6 }, async () => {
    const tab = await newPage();
    for (let item = queue.shift(); item !== undefined; item = queue.shift()) await check(tab, item);
    await tab.context().close();
  }));
}
const sourceName = (url) => decodeURIComponent(new URL(url).pathname).replace(/^\/api\/source\//, "").replace(/\.html$/, "");

let followed = 0;
try {
  const page = await newPage();
  // 1. The reader's journey from the API index through the frame.
  await page.goto(`${origin}/api/index.html`);
  const frame = page.frameLocator("iframe");
  await page.locator('.side-navigation a[target="document-content"]', { hasText: /^Market\.Bars$/ }).click();
  await frame.locator("h1", { hasText: "Market.Bars" }).waitFor();
  const create = frame.locator("h4", { hasText: /^Create$/ });
  await create.locator(`xpath=following-sibling::a[normalize-space()="${specText}"][1]`).click();
  await page.waitForURL(/market-bars\.ads\.html#L\d+$/);
  let line = await targetLine(page);
  if (!line || !/\bCreate\b/.test(line.text) || !line.visible) fail(`Create specification target: ${JSON.stringify(line)}`);
  await page.goBack();
  await page.waitForURL(/\/api\/index\.html/);
  await frame.locator("h1", { hasText: "Market.Bars" }).waitFor({ timeout: 5000 })
    .catch(() => fail("Back did not return to the Market.Bars API page"));
  if (schema === 2) {
    await frame.locator("h4", { hasText: /^Create$/ })
      .locator('xpath=following-sibling::a[normalize-space()="View body"][1]').click();
    await page.waitForURL(/market-bars\.adb\.html#L\d+$/);
    line = await targetLine(page);
    if (!line || !/\bfunction\s+Create\b/.test(line.text)) fail(`Create body target: ${JSON.stringify(line)}`);
    await page.locator("details summary").click();
    await page.locator("li", { hasText: "Market.Bars.Create (line" })
      .locator('a:text-matches("View specification at line")').click();
    await page.waitForURL(/market-bars\.ads\.html#L\d+$/);
    line = await targetLine(page);
    if (!line || !/\bCreate\b/.test(line.text)) fail(`body-to-specification target: ${JSON.stringify(line)}`);
    await page.goBack();
    await page.waitForURL(/market-bars\.adb\.html#L\d+$/);
  }
  // A line number is a link to its own anchor.
  await page.goto(`${origin}/api/source/${sources[0]}.html`);
  await page.locator('a.source-line-number[href="#L3"]').click();
  line = await targetLine(page);
  if (!line || line.id !== "L3") fail(`line link #L3 did not become the target: ${JSON.stringify(line)}`);

  // 2. Every source link of every package page lands on an existing line.
  const packages = await page.evaluate(async () => {
    const index = await (await fetch("/api/index.html")).text();
    return [...new DOMParser().parseFromString(index, "text/html")
      .querySelectorAll('a[target="document-content"][data-search-kind="package"]')].map((a) => a.getAttribute("href"));
  });
  // Independent pages, so several browser pages share the work.
  await shared([...new Set(packages)], async (tab, href) => {
    await tab.goto(`${origin}/api/${href}`);
    const links = await tab.locator("a.view-source").evaluateAll((as) => as.map((a) => a.href));
    if (!links.length) fail(`${href}: the package page has no source link`);
    for (const url of links) {
      await tab.goto(url);
      followed += 1;
      const hash = new URL(url).hash.slice(1);
      const target = await targetLine(tab);
      if (!target || target.id !== hash || !target.visible) fail(`${url}: target ${JSON.stringify(target)}`);
    }
  });

  // 3. The code element holds exactly the file, and the page returns to the
  // reference page of the package it belongs to.
  await shared([...sources, ...bodies], async (tab, name) => {
    await tab.goto(`${origin}/api/source/${name}.html`);
    const text = await tab.locator("pre.source-code > code").evaluate((c) => c.textContent);
    if (text !== readFileSync(join(root, name), "utf8")) fail(`${name}: page text differs from the file`);
    if (sourceName(tab.url()) !== name) fail(`${name}: unexpected page ${tab.url()}`);
    await tab.locator("a", { hasText: /^Back to API documentation$/ }).click();
    await tab.waitForURL(/\/api\/[0-9a-f]{64}\.html$/);
    const back = await tab.locator("a.view-source").first().getAttribute("href");
    const stem = (path) => path.split("/").pop().replace(/\.ad[bs](\.html.*)?$/, "");
    if (stem(back) !== stem(name)) fail(`${name}: returned to the page of ${back}`);
  });

  // 4. Without JavaScript, a line anchor still works.
  const plain = await newPage({ javaScriptEnabled: false });
  await plain.goto(`${origin}/api/source/${sources[0]}.html#L2`);
  line = await targetLine(plain);
  if (!line || line.id !== "L2") fail(`no-JavaScript line anchor: ${JSON.stringify(line)}`);

  // 5. Documentation search still finds packages.
  await page.goto(`${origin}/api/index.html`);
  await page.locator("#package-search").fill("Indicators.SMA");
  await page.waitForFunction(() => document.querySelector("#package-results")?.textContent.trim().length > 0);
  const results = await page.locator("#package-results").textContent();
  if (!/\d/.test(results)) fail(`search reported no results: ${results}`);
} catch (error) {
  fail(`browser check stopped: ${error.stack ?? error}`);
} finally {
  await browser.close();
  server.close();
}

if (failures.length) {
  console.error("docs-browser: source browsing check failed:\n  " + failures.join("\n  "));
  process.exit(1);
}
console.log(`docs-browser: schema ${schema}: journey, ${followed} source links, ${sources.length + bodies.length} ` +
  "page texts, no-JavaScript anchors and search verified in Chromium; no request left loopback");
