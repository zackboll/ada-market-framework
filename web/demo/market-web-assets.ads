--  SPDX-License-Identifier: Apache-2.0

--  Bundled, immutable browser assets. The server opens no runtime files.
--  The demo page loads `/api/v1/health` and `/api/v1/demo/bars` from the
--  same origin and renders the values as text.
private package Market.Web.Assets is
   use ASCII;

   --  The demo page, served at `/`.
   HTML : constant String :=
     "<!doctype html>" & LF &
     "<html lang=""en"">" & LF &
     "<meta charset=""utf-8"">" & LF &
     "<meta name=""viewport"" content=""width=device-width, initial-scale=1"">" & LF &
     "<title>Ada Market Framework</title>" & LF &
     "<link rel=""stylesheet"" href=""/assets/demo.css"">" & LF &
     "<script defer src=""/assets/demo.js""></script>" & LF &
     "<main>" & LF &
     "<h1>Ada Market Framework</h1>" & LF &
     "<p id=""status"" role=""status"">Loading local demo…</p>" & LF &
     "<table>" & LF &
     "<caption>SYNTHA — invented daily observations (USD)</caption>" & LF &
     "<thead><tr><th scope=""col"">Timestamp (UTC)</th><th scope=""col"">Open</th>" & LF &
     "<th scope=""col"">High</th><th scope=""col"">Low</th>" & LF &
     "<th scope=""col"">Close</th><th scope=""col"">Volume</th></tr></thead>" & LF &
     "<tbody id=""bars""></tbody>" & LF &
     "</table>" & LF &
     "<noscript>JavaScript is needed to load the synthetic data.</noscript>" & LF &
     "</main>" & LF &
     "</html>" & LF;

   --  The demo style sheet, served at `/assets/demo.css`.
   CSS : constant String :=
     "body { font: 1rem system-ui, sans-serif; margin: 2rem; }" & LF &
     "main { overflow-x: auto; }" & LF &
     "table { border-collapse: collapse; font-variant-numeric: tabular-nums; }" & LF &
     "th, td { border: 1px solid #999; padding: .5rem; text-align: right; }" & LF &
     "th:first-child, td:first-child { text-align: left; }" & LF;

   --  The demo script, served at `/assets/demo.js`.
   JS : constant String :=
     "'use strict';" & LF &
     "const statusElement = document.querySelector('#status');" & LF &
     "async function getJSON(url) {" & LF &
     "  const response = await fetch(url, {redirect: 'error'});" & LF &
     "  if (!response.ok) throw new Error('Request failed');" & LF &
     "  return response.json();" & LF &
     "}" & LF &
     "async function loadDemo() {" & LF &
     "  try {" & LF &
     "    const health = await getJSON('/api/v1/health');" & LF &
     "    if (health.status !== 'ok' || health.api_version !== 1) throw new Error('Invalid health');" & LF &
     "    const query = new URLSearchParams({symbol: 'SYNTHA'," & LF &
     "      start: '2024-01-02T05:00:00Z', end: '2024-01-04T05:00:00Z'});" & LF &
     "    const demo = await getJSON('/api/v1/demo/bars?' + query);" & LF &
     "    const rows = document.createDocumentFragment();" & LF &
     "    for (const bar of demo.bars) {" & LF &
     "      const row = rows.appendChild(document.createElement('tr'));" & LF &
     "      for (const field of ['timestamp', 'open', 'high', 'low', 'close', 'volume']) {" & LF &
     "        row.appendChild(document.createElement('td')).textContent = bar[field];" & LF &
     "      }" & LF &
     "    }" & LF &
     "    document.querySelector('#bars').replaceChildren(rows);" & LF &
     "    statusElement.textContent = `Local API v1 is ready. ${demo.bars.length} synthetic bars.`;" & LF &
     "  } catch {" & LF &
     "    statusElement.textContent = 'Could not load the local demo. Check that market-server is running.';" & LF &
     "  }" & LF &
     "}" & LF &
     "loadDemo();" & LF;
end Market.Web.Assets;