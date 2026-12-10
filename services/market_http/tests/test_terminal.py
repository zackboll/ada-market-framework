# SPDX-License-Identifier: Apache-2.0
"""Production byte, data, route and lifecycle checks; no browser or npm needed."""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
from shutil import copytree, copyfile
import socket
import subprocess
from tempfile import TemporaryDirectory
import unittest
from urllib.parse import urlencode

from test_web import BIN, HEALTH, SECRET, TIMEOUT, request, server


ROOT = BIN.parents[1]
BUILD = ROOT / "build/terminal"
EMBED = ROOT / "web/frontend/scripts/embed_assets.py"
CHART = "/api/v1/demo/chart-bars"
BOUNDARY = "9999999999.99999999"
ASSET_LIMIT = 393_216
API_LIMIT = 65_536
MIME = {"/charts": "text/html; charset=utf-8",
        "/charts-assets/terminal.css": "text/css; charset=utf-8",
        "/charts-assets/terminal.js": "text/javascript; charset=utf-8",
        "/charts-assets/notices.txt": "text/plain; charset=utf-8"}


def chart_query(start="2024-01-01T00:00:00Z", end="2024-12-31T23:59:59Z", symbol="SYNTHD", **options):
    return CHART + "?" + urlencode(dict(symbol=symbol, start=start, end=end, **options))


class TerminalTests(unittest.TestCase):
    def test_chart_contract(self):
        with server("market-terminal") as port:
            def bars(path):
                status, headers, body = request(port, path, read_limit=API_LIMIT + 1)
                self.assertEqual(status, 200, body[:500])
                self.assertEqual(headers["Content-Type"], "application/json")
                self.assertEqual(int(headers["Content-Length"]), len(body))
                self.assertLessEqual(len(body), API_LIMIT)
                return json.loads(body), body

            data, body = bars(chart_query(limit="252"))
            self.assertGreater(len(body), 4096)
            self.assertEqual(bars(chart_query())[1], body)
            self.assertEqual(data["schema_version"], 1)
            self.assertEqual(data["series"], dict(symbol="SYNTHD", timeframe="1Day", currency="USD",
                                                  feed="synthetic", provider="synthetic", adjustment="raw"))
            rows = data["bars"]
            self.assertEqual(len(rows), 252)
            times = [row["timestamp"] for row in rows]
            self.assertEqual(times, sorted(set(times)))
            self.assertEqual((times[0], times[-1]), ("2024-01-02T05:00:00Z", "2024-12-18T05:00:00Z"))
            parsed = list(map(datetime.fromisoformat, times))
            self.assertEqual({d.hour for d in parsed}, {4, 5})
            self.assertTrue(any((b.date() - a.date()).days > 1 for a, b in zip(parsed, parsed[1:])))
            directions = set()
            for row in rows:
                self.assertEqual(set(row), {"timestamp", "open", "high", "low", "close", "volume"})
                for name in ("open", "high", "low", "close", "volume"):
                    self.assertRegex(row[name], r"^(0|[1-9]\d{0,9})\.\d{8}$")
                o, h, l, c, v = map(Decimal, (row[k] for k in ("open", "high", "low", "close", "volume")))
                self.assertTrue(0 < l <= min(o, c) <= max(o, c) <= h)
                self.assertTrue(0 <= v <= Decimal(BOUNDARY))
                directions.add(c > o)
            self.assertEqual(directions, {True, False})
            self.assertEqual(rows[0]["volume"], "0.00000001")
            self.assertEqual(rows[-1]["volume"], BOUNDARY)
            self.assertEqual(bars(chart_query(times[-2], times[-1], limit="2"))[0]["bars"], rows[-2:])
            self.assertEqual(bars(chart_query(times[-1], times[-1], limit="1"))[0]["bars"], rows[-1:])
            self.assertEqual(bars(chart_query(end="2024-01-01T00:00:00Z"))[0]["bars"], [])

            for path, code in [(chart_query(limit="251"), "result_limit"), (chart_query(limit="1"), "result_limit"),
                               (chart_query(limit="253"), "invalid_query"), (chart_query(limit="01"), "invalid_query"),
                               (chart_query(limit="0"), "invalid_query"), (chart_query(limit="%0A"), "invalid_query"),
                               (chart_query(symbol="SYNTHA"), "invalid_query"), (CHART, "invalid_query"),
                               (chart_query(end="2024-02-30T05:00:00Z"), "invalid_query"),
                               (chart_query(start=times[-1], end=times[0]), "invalid_query"),
                               (chart_query(limit="1") + "&limit=2", "invalid_query")]:
                with self.subTest(path=path):
                    status, headers, error = request(port, path)
                    self.assertEqual(status, 400, error)
                    self.assertEqual(int(headers["Content-Length"]), len(error))
                    self.assertEqual(json.loads(error)["error"]["code"], code)
                    self.assertNotIn(b'"bars"', error)
            self.assertEqual(request(port, HEALTH)[0], 200)

    def test_assets_security_and_transmission(self):
        subprocess.run(["python3", EMBED, "--check"], check=True, timeout=TIMEOUT)
        inventory = json.loads((BUILD / "generated/manifest.json").read_bytes())
        self.assertEqual(inventory.keys(), MIME.keys())
        self.assertLessEqual(sum(asset["bytes"] for asset in inventory.values()), 524_288)
        with server("market-terminal", sentinel=True) as port:
            def embedded(path):
                result = request(port, path, read_limit=ASSET_LIMIT + 1)
                entry = inventory[path]
                status, headers, body = result
                self.assertEqual(status, 200)
                self.assertEqual(headers["Content-Type"], MIME[path])
                self.assertEqual(headers["X-Content-Type-Options"], "nosniff")
                self.assertEqual(headers["Cache-Control"], "no-store")
                self.assertEqual(headers["Connection"], "close")
                self.assertNotIn("Access-Control-Allow-Origin", headers)
                csp = headers["Content-Security-Policy"]
                self.assertIn("default-src 'none'; script-src 'self'; style-src 'self'", csp)
                self.assertNotIn("'unsafe-inline'", csp)
                self.assertNotIn("'unsafe-eval'", csp)
                self.assertEqual("img-src data:" in csp, path == "/charts")
                self.assertEqual(int(headers["Content-Length"]), entry["bytes"])
                self.assertLessEqual(len(body), ASSET_LIMIT)
                self.assertEqual(sha256(body).hexdigest(), entry["sha256"])
                self.assertEqual(body, (BUILD / "dist" / entry["file"]).read_bytes())
                self.assertNotIn(SECRET.encode(), body)
                return len(body)

            # Multiple real responses, including JS well above Sparrow's 64 KiB retention size.
            with ThreadPoolExecutor(4) as pool:
                sizes = list(pool.map(embedded, [*MIME, *MIME]))
            self.assertGreater(sizes[2], 65_536)
            for path in ("/charts/", "/%63harts", "/charts-assets/terminal.js.map", "/src/main.ts",
                         "/node_modules/lightweight-charts/package.json", "/.env", "/example.sqlite3",
                         "/charts-assets/../.env"):
                self.assertEqual(request(port, path)[0], 404, path)
            self.assertEqual(request(port, "/charts?")[0], 400)
            self.assertEqual(request(port, "/charts", headers={"Host": "foreign.invalid"})[0], 400)
            self.assertEqual(request(port, chart_query(), headers={"Origin": "https://foreign.invalid"})[0], 400)
            self.assertEqual(request(port, "/charts", method="POST")[0], 405)
            # Abandon a large request and verify the listener stays usable.
            with socket.create_connection(("127.0.0.1", port), timeout=TIMEOUT) as peer:
                peer.sendall(f"GET /charts-assets/terminal.js HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n".encode())
            self.assertEqual(request(port, HEALTH)[0], 200)

    def test_embedder_rejects_stale_missing_and_out_of_budget_assets(self):
        # Work in isolation: never modify the binaries or assets under qualification.
        with TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            copytree(ROOT / "web/frontend/legal", tmp / "web/frontend/legal")
            script = tmp / "web/frontend/scripts/embed_assets.py"
            script.parent.mkdir()
            copyfile(EMBED, script)
            copyfile(ROOT / "LICENSE", tmp / "LICENSE")
            copytree(BUILD, tmp / "build/terminal")
            dist = tmp / "build/terminal/dist"
            package = tmp / "build/terminal/generated/market-web-terminal_assets.adb"
            initial = package.read_bytes()

            def run(*args, error=None):
                result = subprocess.run(["python3", script, *args], capture_output=True, timeout=TIMEOUT)
                self.assertEqual(result.returncode, 1 if error else 0, result.stderr)
                if error:
                    self.assertIn(error.encode(), result.stderr)

            run()
            self.assertEqual(package.read_bytes(), initial)
            package.unlink()
            run("--check", error="No such file")
            run()
            css = dist / "charts-assets/terminal.css"
            with css.open("ab") as stream:
                stream.write(b"\n/* changed */\n")
            run("--check", error="stale generated asset")
            css.unlink()
            run(error="unexpected asset inventory")
            css.write_bytes(b"x" * (ASSET_LIMIT + 1))
            run(error="outside size bound")
            css.write_bytes(b"x" * ASSET_LIMIT)
            run(error="aggregate asset budget exceeded")
            self.assertEqual(package.read_bytes(), initial)


if __name__ == "__main__":
    unittest.main(verbosity=2)