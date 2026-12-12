# SPDX-License-Identifier: Apache-2.0
"""Exercise the real Ada server; all paths, tokens and observations are invented."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager, closing
from datetime import date, timedelta
from decimal import Decimal
import http.client
import json
import os
from pathlib import Path
import select
import shutil
import signal
import socket
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import unittest
from urllib.parse import urlencode


ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "services/market_http/tests"))
from test_web import (BIN, HEALTH, TIMEOUT, authority, connect, head,
                      listening_endpoints, raw, request, reserve)

SERVER = BIN / "market-history-server"
AUDIT = ROOT / "build/obj/market_history_server/history_audit.so"
SYMBOLS, SERIES, BARS, AVAILABILITY = (f"/api/v1/history/{name}" for name in ("symbols", "series", "bars", "availability"))
TOKEN = "a0123456789BCDEF" * 4  # Invented, never use outside the test.
AUTH = {"Authorization": f"Bearer {TOKEN}"}
PRIVATE = "invented-private-metadata-WEB-003"
KEYS = "provider symbol feed adjustment timeframe currency asof".split()
COLUMNS = "timestamp open high low close volume".split()
KEY_SQL = ",".join(KEYS)
KEY_WHERE = " AND ".join(f"{key}=?" for key in KEYS)
BASE = dict(zip(KEYS, ("alpaca", "SYNTHA", "sip", "raw", "1Day", "USD", "2024-12-31")))
T1, T2, T3 = (f"2024-01-0{i}T05:00:00Z" for i in (2, 3, 5))
WIDE = "Z" * 32
WIDE_KEY = dict(zip(KEYS, ("synthetic", WIDE, "synthetic", "dividend", "1Day", "ZZZ", "2024-12-31")))
MAX = 999_999_999_999_999_999
WIDE_FIRST = date(2020, 1, 1)
WIDE_TIMES = [(WIDE_FIRST + timedelta(days=i)).isoformat() + "T05:00:00Z" for i in range(1001)]


def uri(path, **params):
    return path + "?" + urlencode(params)


def escaped_uri(path, **params):
    return path + "?" + "&".join(k + "=" + "".join(f"%{ord(c):02X}" for c in v) for k, v in params.items())


def bars(key=BASE, start=T1, end=T3, **params):
    return uri(BARS, **key, start=start, end=end, **params)


def availability(key=BASE):
    return uri(AVAILABILITY, **key)


def extent(key, count=0, first=None, last=None, recommended_day=None):
    return dict(schema_version=1, series=key, observation_count=str(count), first_timestamp=first,
                last_timestamp=last, suggested_range=None if recommended_day is None else
                dict(start=recommended_day + "T00:00:00Z", end=last[:10] + "T23:59:59Z"))


def writable(path):
    return closing(sqlite3.connect(path, timeout=1, isolation_level=None))


def keys(key):
    return tuple(key[k] for k in KEYS)


def add(db, key, stamp, *values):
    marks = ",".join("?" for _ in range(13))
    db.execute(f"INSERT INTO bars ({KEY_SQL},{','.join(COLUMNS)}) VALUES ({marks})",
               (*keys(key), stamp, *values))


def populate(path):
    with writable(path) as db:
        db.execute("BEGIN IMMEDIATE")
        # Raw data is deliberately inserted out of chronological order. T2 is missing.
        for i, stamp in enumerate((T3, T1)):
            add(db, BASE, stamp, MAX - i - 1, MAX, 1, 123456789123 + i, MAX - i)
        for i, changes in enumerate(({"feed": "iex"}, {"adjustment": "split"}, {"currency": "CAD"},
                                     {"asof": "2024-12-30"}, {"provider": "synthetic", "feed": "synthetic"},
                                     {"timeframe": "1Min"})):
            add(db, BASE | changes, T1, 101 + i, 110 + i, 100 + i, 103 + i, i)
        for i in range(262):
            add(db, BASE | {"symbol": f"Y{i:031d}"}, T1, 1, 1, 1, 1, 0)
        for stamp in WIDE_TIMES:
            add(db, WIDE_KEY, stamp, MAX, MAX, MAX, MAX, MAX)
        for i in range(134):
            add(db, WIDE_KEY | {"timeframe": f"{'X' * 13}{i:03}"}, T1, 1, 1, 1, 1, 0)
        db.execute("INSERT INTO datasets VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                   ("a" * 64, "synthetic", PRIVATE, "test", "test", 1, T1, T3, 1, 1, PRIVATE.encode()))
        db.execute("INSERT INTO dataset_bars VALUES(?,1)", ("a" * 64,))
        db.execute("COMMIT")


def oracle(path, key, start, end):
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
        rows = db.execute(f"SELECT {','.join(COLUMNS)} FROM bars WHERE {KEY_WHERE} "
                          "AND timestamp BETWEEN ? AND ? ORDER BY timestamp", (*keys(key), start, end))
        return [dict(zip(COLUMNS, (stamp, *(f"{Decimal(v).scaleb(-8):.8f}" for v in values))))
                for stamp, *values in rows]


class HistoricalTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory(prefix="history-web-invented-")
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name).resolve()
        self.assertEqual(self.directory.stat().st_mode & 0o777, 0o700)
        self.db = self.directory / "invented.db"
        self.token = self.directory / "invented-token"
        self.token.write_text(TOKEN + "\n", encoding="ascii")
        self.token.chmod(0o600)
        subprocess.run([BIN / "market-storage", "init", "--db", self.db], check=True, capture_output=True)
        self.env = {"LANG": "C", "TZ": "UTC", "HOME": str(self.directory), "PATH": "/nonexistent",
                    "HOST": "0.0.0.0", "PORT": "1", "ACCESS_LOG": "true"}

    def command(self, port, db=None, token=None):
        return [SERVER, "--db", db or self.db, "--token-file", token or self.token, "--port", str(port)]

    def private(self, data):
        for value in (PRIVATE, TOKEN, str(self.directory), self.db.name, self.token.name):
            self.assertNotIn(value.encode(), data)

    @contextmanager
    def server(self, stop_signal=signal.SIGTERM, extra_env=None, pass_fds=()):
        with reserve() as held:
            port = held.getsockname()[1]
        process = subprocess.Popen(self.command(port), env=self.env | (extra_env or {}), cwd=self.directory,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, pass_fds=pass_fds)
        try:
            until = time.monotonic() + TIMEOUT
            while time.monotonic() < until and process.poll() is None:
                try:
                    if request(port, HEALTH)[0] == 200:
                        break
                except ConnectionRefusedError:
                    pass
                time.sleep(0.02)
            else:
                self.fail("server did not become ready")
            self.assertEqual(listening_endpoints(process.pid), {("tcp", f"0100007F:{port:04X}")})
            yield port
            process.send_signal(stop_signal)
            out, err = process.communicate(timeout=TIMEOUT)
            self.private(out + err)
            self.assertEqual((process.returncode, out, err),
                             (0, b"market-history-server: ready\nmarket-history-server: stopped\n", b""))
            with socket.socket() as again:
                again.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                again.bind(("127.0.0.1", port))
                again.listen()
        finally:
            if process.poll() is None:
                process.kill()
            process.communicate(timeout=TIMEOUT)

    def app(self, response, status):
        code, headers, data = response
        self.assertEqual(code, status, data[:200])
        self.assertEqual(headers.get_all("Content-Type"), ["application/json"])
        self.assertLessEqual(len(data), 256 * 1024 if status == 200 else 4096)
        self.assertEqual(len(data), int(headers["Content-Length"]))
        self.assertEqual(headers.get("Cache-Control"), "no-store")
        self.assertEqual(headers.get("X-Frame-Options"), "DENY")
        self.assertEqual(headers.get("X-Content-Type-Options"), "nosniff")
        self.assertIn("frame-ancestors 'none'", headers.get("Content-Security-Policy", ""))
        self.assertIsNone(headers.get("Access-Control-Allow-Origin"))
        self.assertIsNone(headers.get("Set-Cookie"))
        self.private(data + str(headers).encode())
        return json.loads(data)

    def get(self, port, target, headers=AUTH):
        return request(port, target, headers=headers, read_limit=256 * 1024 + 1)

    def ok(self, port, target):
        return self.app(self.get(port, target), 200)

    def error(self, response, status, code):
        body = self.app(response, status)
        self.assertEqual(set(body), {"error"})
        self.assertEqual(set(body["error"]), {"code", "message"})
        self.assertEqual(body["error"]["code"], code)

    def test_empty_and_read_only(self):
        before = self.db.read_bytes()
        self.db.chmod(0o400)
        self.directory.chmod(0o700)
        with self.server(stop_signal=signal.SIGINT) as port:
            self.assertEqual(self.ok(port, SYMBOLS), dict(schema_version=1, symbols=[], next_after=None))
            self.assertEqual(self.ok(port, uri(SERIES, symbol="NONE")),
                             dict(schema_version=1, series=[], next_after=None))
            self.assertEqual(self.ok(port, bars()), dict(schema_version=1, series=BASE, bars=[]))
            self.assertEqual(self.ok(port, availability()), extent(BASE))
            self.assertEqual(set(self.directory.iterdir()), {self.db, self.token})
        self.assertEqual(self.db.read_bytes(), before)

    def test_availability_whole_days_and_full_identity(self):
        populate(self.db)
        exact, split_day, crowded = [BASE | {"symbol": name} for name in ("EXACT", "BOUNDARY", "CROWDED")]
        sparse = [T1, T3, "2024-10-30T13:00:00Z", "2025-02-20T17:42:01Z"]
        same_day = [f"2024-01-02T00:{i // 60:02d}:{i % 60:02d}Z" for i in range(1001)]
        with writable(self.db) as db:
            db.execute("BEGIN IMMEDIATE")
            for key, stamps in ((BASE, sparse[2:]), (exact, WIDE_TIMES[:1000]),
                                (split_day, ["2020-01-01T23:59:59Z", *WIDE_TIMES[:1000]]),
                                (crowded, [T1, *[t.replace("01-02", "01-03") for t in same_day]])):
                for stamp in stamps:
                    add(db, key, stamp, 1, 1, 1, 1, 0)
            db.execute("COMMIT")
        before = self.db.read_bytes()
        with self.server() as port:
            self.assertEqual(self.ok(port, availability()), extent(BASE, 4, sparse[0], sparse[-1], sparse[0][:10]))
            for changes in ({"feed": "iex"}, {"adjustment": "split"}, {"currency": "CAD"}, {"asof": "2024-12-30"},
                            {"provider": "synthetic", "feed": "synthetic"}):
                key = BASE | changes
                self.assertEqual(self.ok(port, availability(key)), extent(key, 1, T1, T1, T1[:10]))
            for changes in ({"symbol": "UNKNOWN"}, {"currency": "EUR"}):
                key = BASE | changes
                self.assertEqual(self.ok(port, availability(key)), extent(key))
            for key, count, last, start_day, recommended_rows in (
                (exact, 1000, WIDE_TIMES[999], "2020-01-01", 1000),
                (WIDE_KEY, 1001, WIDE_TIMES[1000], "2020-01-02", 1000),
                (split_day, 1001, WIDE_TIMES[999], "2020-01-02", 999),
            ):
                reply = self.get(port, escaped_uri(AVAILABILITY, **key))
                self.assertLess(len(reply[2]), 512)
                result = self.app(reply, 200)
                self.assertEqual(result, extent(key, count, WIDE_TIMES[0], last, start_day))
                recommended = result["suggested_range"]
                observed = self.ok(port, bars(key, **recommended, limit=1000))["bars"]
                self.assertEqual(observed, oracle(self.db, key, **recommended))
                self.assertEqual(len(observed), recommended_rows)
            self.assertEqual(self.ok(port, availability(crowded)),
                             extent(crowded, 1002, T1, same_day[-1].replace("01-02", "01-03")))
        self.assertEqual(self.db.read_bytes(), before)
        self.assertEqual(set(self.directory.iterdir()), {self.db, self.token})

    def test_discovery_and_exact_selection(self):
        populate(self.db)
        before = self.db.read_bytes()
        with self.server() as port, writable(self.db) as db:
            expected = [value for value, in db.execute("SELECT DISTINCT symbol FROM bars ORDER BY symbol")]
            first = self.ok(port, SYMBOLS)
            self.assertEqual(first, dict(schema_version=1, symbols=expected[:100], next_after=expected[99]))
            target = uri(SYMBOLS, limit=256)
            first = self.ok(port, target)
            self.assertEqual(first, dict(schema_version=1, symbols=expected[:256], next_after=expected[255]))
            target = escaped_uri(SYMBOLS, limit="256", after=first["next_after"])
            self.assertEqual(len(target), 142)
            last = self.ok(port, target)
            self.assertEqual(last, dict(schema_version=1, symbols=expected[256:], next_after=None))
            self.assertEqual(self.ok(port, uri(SYMBOLS, after=WIDE))["symbols"], [])

            def page(symbol, limit):
                actual, cursor = [], None
                target = uri(SERIES, symbol=symbol, limit=limit)
                for _ in range(10):
                    result = self.ok(port, target)
                    self.assertEqual(set(result), {"schema_version", "series", "next_after"})
                    self.assertEqual(result["schema_version"], 1)
                    actual.extend(result["series"])
                    cursor = result["next_after"]
                    if cursor is None:
                        break
                    self.assertEqual(cursor, "~".join(keys(actual[-1])))
                    target = escaped_uri(SERIES, symbol=symbol, limit=str(limit), after=cursor)
                    self.assertLessEqual(len(target), 512)
                    if symbol == WIDE:
                        self.assertEqual(len(target), 428)
                self.assertIsNone(cursor)
                self.assertEqual(actual, [dict(zip(KEYS, row)) for row in db.execute(
                    f"SELECT DISTINCT {KEY_SQL} FROM bars WHERE symbol=? ORDER BY {KEY_SQL}", (symbol,))])
                return actual

            for key in page(BASE["symbol"], 2):
                if key["timeframe"] != "1Day":
                    self.error(self.get(port, bars(key)), 422, "unsupported_series")
                else:
                    self.assertEqual(self.ok(port, bars(key)),
                                     dict(schema_version=1, series=key, bars=oracle(self.db, key, T1, T3)))
            page(WIDE, 128)
            self.assertEqual(len(self.ok(port, uri(SERIES, symbol=WIDE))["series"]), 100)
            for start, end, count in ((T1, T1, 1), (T3, T3, 1), (T2, T2, 0), (T1, T3, 2)):
                result = self.ok(port, bars(start=start, end=end))
                self.assertEqual(len(result["bars"]), count)
                self.assertEqual(result["bars"], oracle(self.db, BASE, start, end))
            self.assertEqual(self.ok(port, bars(BASE | {"currency": "EUR"}))["bars"], [])
            self.assertEqual(self.ok(port, bars(BASE | {"symbol": "NONE"}))["bars"], [])
            self.error(self.get(port, bars(limit=1)), 400, "result_limit")
            self.error(self.get(port, bars(WIDE_KEY, WIDE_TIMES[0], WIDE_TIMES[252])), 400, "result_limit")
            self.error(self.get(port, bars(WIDE_KEY, WIDE_TIMES[0], WIDE_TIMES[-1], limit=1000)),
                       400, "result_limit")
            target = escaped_uri(BARS, **WIDE_KEY, start=WIDE_TIMES[0], end=WIDE_TIMES[-2], limit="1000")
            rep = self.get(port, target)
            body = self.app(rep, 200)
            self.assertEqual(body, dict(schema_version=1, series=WIDE_KEY,
                                        bars=oracle(self.db, WIDE_KEY, WIDE_TIMES[0], WIDE_TIMES[-2])))
            self.assertEqual(len(body["bars"]), 1000)
            print(f"\nmaximum bar response: {len(rep[2])} bytes; 5,000 exact 19-byte decimal strings", flush=True)
            target = escaped_uri(BARS, **(WIDE_KEY | {"timeframe": "X" * 16}), start=T1, end=T3, limit="1000")
            self.assertEqual(len(target), 495)
            self.error(self.get(port, target), 422, "unsupported_series")
            self.assertEqual(set(self.directory.iterdir()), {self.db, self.token})
        self.assertEqual(self.db.read_bytes(), before)

    def test_authority_authorization_and_validation(self):
        with self.server() as port:
            health = self.app(self.get(port, HEALTH, {}), 200)
            self.assertEqual(health, dict(status="ok", service="ada-market-framework", api_version=1))
            for target in (SYMBOLS, SERIES, BARS, availability()):
                self.error(self.get(port, target, {}), 401, "unauthorized")
            for value in ("", "Basic " + TOKEN, "bearer " + TOKEN, "Bearer  " + TOKEN,
                          "Bearer\t" + TOKEN, "Bearer " + TOKEN.lower(), "Bearer " + TOKEN[:-1] + "g",
                          "Bearer " + TOKEN + ", Bearer " + TOKEN, "Bearer " + TOKEN[:-1],
                          "Bearer Z" + TOKEN[1:]):
                with self.subTest(header=value):
                    rep = self.get(port, availability(), {"Authorization": value})
                    self.error(rep, 401, "unauthorized")
                    self.assertEqual(rep[1]["WWW-Authenticate"], "Bearer")
            for second in (AUTH["Authorization"], "", "Invalid"):
                for first, last in ((AUTH["Authorization"], second), (second, AUTH["Authorization"])):
                    self.error(raw(port, head(port, availability()) +
                                   f"Authorization: {first}\r\nauthorization: {last}\r\n\r\n".encode()),
                               401, "unauthorized")
            for headers in ({"Host": "localhost"}, {"Origin": "null"}, {"Origin": "https://wrong.invalid"},
                            {"Origin": f"http://{authority(port)}/"}, {"Host": "bad", "X-Forwarded-Host": authority(port)}):
                self.error(self.get(port, SYMBOLS, AUTH | headers), 400, "invalid_authority")
            exact = "http://" + authority(port)
            self.app(self.get(port, SYMBOLS, AUTH | {"Origin": exact}), 200)
            self.error(raw(port, head(port, SYMBOLS) +
                           f"Origin: {exact}\r\nOrigin: {exact}\r\n\r\n".encode()), 400, "invalid_authority")
            self.error(self.get(port, uri(SYMBOLS, token=TOKEN), {}), 401, "unauthorized")
            self.error(self.get(port, uri(SYMBOLS, token=TOKEN)), 400, "invalid_query")
            self.error(self.get(port, SYMBOLS, {"Cookie": "token=" + TOKEN}), 401, "unauthorized")
            self.error(self.get(port, SYMBOLS, AUTH | {"Expect": "100-continue"}), 400, "unexpected_body")
            self.assertEqual(raw(port, head(port, SYMBOLS) + b"Content-Length: 1\r\n\r\nx")[0], 413)
            rep = request(port, SYMBOLS, method="OPTIONS", headers=AUTH)
            self.error(rep, 405, "method_not_allowed")
            self.assertEqual(rep[1]["Allow"], "GET")
            for target in ("/", "/api/v1/demo/bars", "/charts", "/invented.db", "/invented-token",
                           SYMBOLS + "/", SYMBOLS.replace("symbols", "%73ymbols"), "/api/v1/history/other"):
                self.error(self.get(port, target), 404, "not_found")
            for target in (SYMBOLS + s for s in ("?", "?limit=0", "?limit=0256", "?limit=257", "?limit=+1",
                                                 "?limit=1&limit=1", "?%6cimit=1", "?after=a", "?after=%00",
                                                 "?after=%GG", "?after=", "?after=AA&", "?db=%2Ftmp%2Fprivate")):
                self.error(self.get(port, target), 400, "invalid_query")
            for target in (AVAILABILITY, AVAILABILITY + "?", availability() + "&symbol=SYNTHA",
                           availability() + "&limit=1000", availability() + "&start=" + T1,
                           availability() + "&unknown=x", availability() + "&",
                           availability(BASE | {"asof": "2024-02-30"}), availability(BASE | {"feed": "synthetic"}),
                           availability().replace("SYNTHA", "%GG"), availability().replace("SYNTHA", ""),
                           *[availability({k: v for k, v in BASE.items() if k != field}) for field in BASE]):
                self.error(self.get(port, target), 400, "invalid_query")
            self.error(self.get(port, availability(BASE | {"timeframe": "X" * 16})), 422, "unsupported_series")
            for headers in ({"Host": "localhost"}, {"Origin": "https://wrong.invalid"}):
                self.error(self.get(port, availability(), AUTH | headers), 400, "invalid_authority")
            for target in (SERIES, uri(SERIES, symbol="SYNTHA", limit=129),
                           uri(SERIES, symbol="SYNTHA", after="~".join(keys(BASE | {"symbol": "OTHER"}))),
                           uri(SERIES, symbol="SYNTHA", after="~".join(keys(BASE)) + "~"),
                           uri(SERIES, symbol="SYNTHA", after="~".join(keys(BASE | {"asof": "2024-02-30"}))),
                           BARS, bars(BASE | {"feed": "synthetic"}), bars(BASE | {"asof": "2024-02-30"}),
                           bars(start="2024-01-01T00:00:00+00:00"), bars(start=T3, end=T1), bars(limit=1001),
                           *[bars({k: v for k, v in BASE.items() if k != field}) for field in BASE]):
                self.error(self.get(port, target), 400, "invalid_query")
            long_target = SYMBOLS + "?q=" + "x" * (512 - len(SYMBOLS + "?q="))
            self.error(self.get(port, long_target), 400, "invalid_query")
            self.error(self.get(port, long_target + "x"), 414, "target_too_long")

            # Startup snapshot: a newly provisioned token does not affect this process.
            new = "F" * 64
            self.token.write_text(new, encoding="ascii")
            self.ok(port, SYMBOLS)
            self.error(self.get(port, SYMBOLS, {"Authorization": "Bearer " + new}), 401, "unauthorized")

    def rejected(self, db=None, token=None):
        with reserve() as held:
            port = held.getsockname()[1]
        result = subprocess.run(self.command(port, db, token), cwd=self.directory, env=self.env,
                                capture_output=True, timeout=TIMEOUT)
        self.private(result.stdout + result.stderr)
        self.assertEqual((result.returncode, result.stdout, result.stderr),
                         (1, b"", b"market-history-server: startup failed (configuration, database, or listener)\n"))
        with self.assertRaises(ConnectionRefusedError):
            connect(port).close()

    def test_reject_unsafe_startup(self):
        missing = self.directory / "missing"
        self.rejected(db=missing)
        self.rejected(token=missing)
        self.assertFalse(missing.exists())
        self.token.chmod(0o640)
        self.rejected()
        self.token.chmod(0o600)
        for text in (TOKEN[:-1], TOKEN + "\r\n", TOKEN + "\n\n", "G" + TOKEN[1:], TOKEN + "x" * 1000):
            self.token.write_text(text, encoding="ascii")
            self.rejected()
        self.token.write_text(TOKEN, encoding="ascii")
        for source in (self.db, self.token):
            name = self.directory / "alias"
            name.symlink_to(source)
            self.rejected(db=name) if source == self.db else self.rejected(token=name)
            name.unlink()
            os.link(source, name)
            self.rejected(db=name) if source == self.db else self.rejected(token=name)
            name.unlink()
        fifo = self.directory / "fifo"
        os.mkfifo(fifo, 0o600)
        self.rejected(db=fifo)
        self.rejected(token=fifo)
        self.rejected(token=self.directory)
        self.db.chmod(0o644)
        self.rejected()
        self.db.chmod(0o600)
        self.directory.chmod(0o755)
        try:
            self.rejected()
        finally:
            self.directory.chmod(0o700)

        checkout = self.directory / "checkout"
        checkout.mkdir(mode=0o700)
        (checkout / ".git").write_text("gitdir: invented\n", encoding="ascii")
        for source in (self.db, self.token):
            copy = Path(shutil.copy2(source, checkout))
            self.rejected(db=copy) if source == self.db else self.rejected(token=copy)
        alias = checkout / "outside"
        alias.symlink_to(self.directory, target_is_directory=True)
        self.rejected(db=alias / self.db.name)
        self.rejected(token=alias / self.token.name)
        into = self.directory / "into"
        into.symlink_to(checkout, target_is_directory=True)
        self.rejected(db=into / self.db.name)
        self.rejected(token=into / self.token.name)

        unrelated = self.directory / "unrelated"
        unrelated.write_text(PRIVATE, encoding="ascii")
        unrelated.chmod(0o600)
        self.rejected(db=unrelated)
        unrelated.unlink()
        with writable(unrelated) as db:
            db.execute("CREATE TABLE unrelated(value TEXT)")
        unrelated.chmod(0o600)
        self.rejected(db=unrelated)
        with writable(self.db) as db:
            db.execute("PRAGMA user_version=2")
        self.rejected()
        with writable(self.db) as db:
            db.execute("PRAGMA user_version=1")
            db.execute("CREATE TABLE extra(value TEXT)")
        self.rejected()
        with writable(self.db) as db:
            db.execute("DROP TABLE extra")
            self.assertEqual(db.execute("PRAGMA journal_mode=WAL").fetchone(), ("wal",))
        self.assertFalse(Path(str(self.db) + "-wal").exists())
        wal_before = self.db.read_bytes()
        self.rejected()
        self.assertEqual(self.db.read_bytes(), wal_before)
        self.assertFalse(Path(str(self.db) + "-wal").exists())
        self.assertFalse(Path(str(self.db) + "-shm").exists())

    def test_cli_collision_and_busy_startup(self):
        for args in ([], ["--db", str(self.db)], ["--db", "relative", "--token-file", str(self.token)],
                     ["--db", str(self.db), "--token-file", str(self.token), "--port", "65536"]):
            result = subprocess.run([SERVER, *args], cwd=self.directory, env=self.env,
                                    capture_output=True, timeout=TIMEOUT)
            self.private(result.stdout + result.stderr)
            self.assertEqual((result.returncode, result.stdout, result.stderr),
                             (2, b"", b"market-history-server: invalid arguments (see --help)\n"))
        with self.server() as port:
            other = subprocess.run(self.command(port), cwd=self.directory, env=self.env,
                                   capture_output=True, timeout=TIMEOUT)
            self.assertEqual(other.returncode, 1)
            self.assertEqual(other.stdout, b"")
            self.private(other.stderr)
            self.app(self.get(port, HEALTH, {}), 200)
        with writable(self.db) as db:
            db.execute("BEGIN EXCLUSIVE")
            self.rejected()
            db.execute("ROLLBACK")

    def test_busy_writer_reactor_and_shutdown(self):
        populate(self.db)
        with self.server() as port, writable(self.db) as db, ThreadPoolExecutor(1) as pool:
            db.execute("BEGIN EXCLUSIVE")
            try:
                start = time.monotonic()
                pending = pool.submit(self.get, port, availability())
                time.sleep(0.04)
                self.assertFalse(pending.done())
                self.app(self.get(port, HEALTH, {}), 200)
                self.assertFalse(pending.done(), "health waited for the storage worker")
                self.error(pending.result(timeout=2), 503, "database_busy")
                self.assertTrue(0.20 <= time.monotonic() - start < 1.5)
            finally:
                db.execute("ROLLBACK")
            # Commit as an external compatible rollback-journal writer; the
            # persistent connection sees it in the next statement snapshot.
            db.execute("BEGIN IMMEDIATE")
            add(db, BASE | {"symbol": "SYNTHB"}, T2, 1, 2, 1, 2, 3)
            self.assertEqual(self.ok(port, uri(SYMBOLS, after="SYNTHA", limit=1))["symbols"], ["Y" + "0" * 31])
            db.execute("COMMIT")
            self.assertEqual(self.ok(port, uri(SYMBOLS, after="SYNTHA", limit=1))["symbols"], ["SYNTHB"])

            # This row passes SQL shape checks but is invalid in Market.Bars.
            add(db, BASE, "2024-01-04T25:00:00Z", 1, 1, 1, 1, 0)
            self.error(self.get(port, bars()), 500, "database_failure")
            add(db, BASE, "2025-01-04T25:00:00Z", 1, 1, 1, 1, 0)
            self.error(self.get(port, availability()), 500, "database_failure")
            self.app(self.get(port, HEALTH, {}), 200)
            # Leave work in flight while the client disconnects and the main
            # process receives SIGTERM. The harness verifies clean port reuse.
            db.execute("BEGIN EXCLUSIVE")
            with connect(port) as client:
                client.sendall(head(port, SYMBOLS) + f"Authorization: Bearer {TOKEN}\r\n\r\n".encode())
                time.sleep(0.03)

    @contextmanager
    def audit(self, **settings):
        events, send = os.pipe()
        wait, release = os.pipe()
        for fd in (events, send, wait, release):
            self.addCleanup(os.close, fd)
        env = dict(LD_PRELOAD=str(AUDIT), HISTORY_AUDIT_EVENTS=str(send), HISTORY_AUDIT_RELEASE=str(wait), **settings)

        def event(code):
            self.assertEqual(select.select([events], [], [], TIMEOUT)[0], [events])
            self.assertEqual(os.read(events, 1), code)

        with self.server(extra_env=env, pass_fds=(send, wait)) as port:
            yield port, event, lambda: os.write(release, b"G"), events
        event(b"C")

    def test_availability_snapshot_with_external_writer(self):
        populate(self.db)
        newest = "2026-01-01T05:00:00Z"
        with self.audit(HISTORY_AUDIT_SNAPSHOT="1") as (port, event, release, _), writable(self.db) as db, ThreadPoolExecutor(1) as pool:
            db.execute("BEGIN IMMEDIATE")
            add(db, WIDE_KEY, newest, 1, 1, 1, 1, 0)
            pending = pool.submit(self.ok, port, availability(WIDE_KEY))
            try:
                event(b"H")  # sqlite3_step returned the row but has not released the read snapshot.
                db.execute("PRAGMA busy_timeout=0")
                with self.assertRaisesRegex(sqlite3.OperationalError, "database is locked"):
                    db.execute("COMMIT")
            finally:
                release()
            self.assertEqual(pending.result(timeout=TIMEOUT),
                             extent(WIDE_KEY, 1001, WIDE_TIMES[0], WIDE_TIMES[-1], "2020-01-02"))
            db.execute("COMMIT")
            self.assertEqual(self.ok(port, availability(WIDE_KEY)),
                             extent(WIDE_KEY, 1002, WIDE_TIMES[0], newest, "2020-01-03"))
            # A prior recommendation need not still fit on a later snapshot.
            add(db, WIDE_KEY, "2020-01-02T23:59:59Z", 1, 1, 1, 1, 0)
            self.error(self.get(port, bars(WIDE_KEY, "2020-01-02T00:00:00Z", WIDE_TIMES[-1], limit=1000)),
                       400, "result_limit")

    def test_worker_overload_disconnect_and_dependency_boundary(self):
        populate(self.db)
        target = availability()
        with self.audit() as (port, event, release, events):
            self.error(self.get(port, target, {}), 401, "unauthorized")
            self.assertEqual(select.select([events], [], [], 0)[0], [], "unauthorized query reached SQLite")
            active = connect(port)
            queued = []
            wire = head(port, target) + f"Authorization: Bearer {TOKEN}\r\nConnection: close\r\n\r\n".encode()
            try:
                active.sendall(wire)
                event(b"H")
                # Four pending requests while the first statement stays blocked.
                for _ in range(4):
                    client = connect(port)
                    queued.append(client)
                    client.sendall(wire)
                self.app(self.get(port, HEALTH, {}), 200)
                analysis = bars().replace(BARS, "/api/v1/history/analysis") + "&indicators=s2"
                rep = self.get(port, analysis, AUTH | {"Connection": "close"})
                self.assertEqual(rep[0], 503)
                self.assertEqual(rep[2], b"Service Unavailable\n")
                self.assertIsNone(rep[1].get("Access-Control-Allow-Origin"))
                self.private(rep[2])
                active.close()
            finally:
                active.close()
                release()
                # On success each queued caller still gets its own response.
                try:
                    for client in queued:
                        with http.client.HTTPResponse(client) as resp:
                            resp.begin()
                            self.app((resp.status, resp.headers, resp.read(256 * 1024 + 1)), 200)
                finally:
                    for client in queued:
                        client.close()
            self.ok(port, SYMBOLS)
        linked = subprocess.check_output(["ldd", SERVER], text=True)
        symbols = subprocess.check_output(["nm", "--defined-only", SERVER], text=True).lower()
        self.assertIn("libsqlite3", linked)
        for component in ("libcurl", "libpython", "libnode"):
            self.assertNotIn(component, linked)
        for component in ("alpaca__", "market__data_access", "curl_easy"):
            self.assertNotIn(component, symbols)

    def test_query_plans(self):
        populate(self.db)
        predicates = "provider IN ('alpaca','synthetic') AND symbol=?1"
        after = " AND (provider,feed,adjustment,timeframe,currency,asof)>(?3,?4,?5,?6,?7,?8)"
        bar_predicate = " AND ".join(f"{key}=?{i}" for i, key in enumerate(KEYS, 1))
        queries = [
            ("SELECT DISTINCT symbol FROM bars WHERE symbol>?1 ORDER BY symbol LIMIT ?2", ("A", 257),
             "COVERING INDEX bars_by_symbol (symbol>?)"),
            (f"SELECT DISTINCT {KEY_SQL} FROM bars WHERE {predicates} ORDER BY {KEY_SQL} LIMIT ?2",
             (WIDE, 129), "COVERING INDEX sqlite_autoindex_bars_1 (provider=? AND symbol=?)"),
            (f"SELECT DISTINCT {KEY_SQL} FROM bars WHERE {predicates}{after} ORDER BY {KEY_SQL} LIMIT ?2",
             (WIDE, 129, *[WIDE_KEY[k] for k in KEYS if k != "symbol"]),
             "COVERING INDEX sqlite_autoindex_bars_1 (provider=? AND symbol=?)"),
            (f"SELECT {','.join(COLUMNS)} FROM bars WHERE {bar_predicate} AND timestamp BETWEEN ?8 AND ?9"
             " ORDER BY timestamp LIMIT ?10", (*keys(BASE), T1, T3, 1001),
             "INDEX sqlite_autoindex_bars_1 (provider=? AND symbol=? AND feed=? AND adjustment=? AND "
             "timeframe=? AND currency=? AND asof=? AND timestamp>? AND timestamp<?)"),
        ]
        with writable(self.db) as db:
            for sql, args, expected in queries:
                plan = " ".join(row[3] for row in db.execute("EXPLAIN QUERY PLAN " + sql, args))
                print("\nSQLite plan: " + plan, flush=True)
                self.assertIn(expected, plan)
                self.assertNotIn("TEMP B-TREE", plan)
            selected = f" FROM bars WHERE {bar_predicate}"
            availability_sql = ("SELECT count(*),min(timestamp),max(timestamp),CASE WHEN count(*)<=?8 THEN min(timestamp) "
                                f"ELSE (SELECT timestamp{selected} AND timestamp>(SELECT substr(timestamp,1,10)||'T23:59:59Z'"
                                f"{selected} ORDER BY timestamp DESC LIMIT 1 OFFSET ?8) ORDER BY timestamp LIMIT 1) END{selected}")
            detail = [row[3] for row in db.execute("EXPLAIN QUERY PLAN " + availability_sql, (*keys(WIDE_KEY), 1000))]
            print("\nSQLite availability plan: " + " / ".join(detail), flush=True)
            prefix = ("SEARCH bars USING COVERING INDEX sqlite_autoindex_bars_1 "
                      "(provider=? AND symbol=? AND feed=? AND adjustment=? AND timeframe=? AND currency=? AND asof=?")
            self.assertEqual([line for line in detail if line.startswith("SEARCH bars")],
                             [prefix + ")", prefix + " AND timestamp>?)", prefix + ")"])
            self.assertNotIn("TEMP B-TREE", " ".join(detail))


if __name__ == "__main__":
    unittest.main(verbosity=2)