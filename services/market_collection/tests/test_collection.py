# SPDX-License-Identifier: Apache-2.0
"""Exercise the real terminal against private loopback-only fixtures."""

from contextlib import closing, contextmanager
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
import http.client
import json
import os
from pathlib import Path
import socket
import socketserver
import select
import sqlite3
import subprocess
import sys
import tempfile
import threading
import unittest

ROOT = Path(__file__).resolve().parents[3]
for part in ("services/market_data/tests", "services/market_history/tests", "services/market_http/tests"):
    sys.path.insert(0, str(ROOT / part))
from test_data_access import BIN, KEY, SECRET, Fixture, PAGE, certificates, frame, receive, response, server, wait_for
from test_export_import import sample, signed
from test_history import BASE, add, availability, writable
from test_web import raw, reserve

HISTORY = "a1" * 32
TOKEN = "Bc" * 32
PREFIX = "/api/v1/collection/"
ENV = {"LC_ALL": "C", "TZ": "America/New_York", "PATH": "/nonexistent"}
EXE = BIN / "market-collection-terminal"
SUBMISSION = {"schema_version": 1, "submission_id": "invented-1", "symbols": ["SYNTHA", "SYNTHB"],
              "start": "2024-01-02", "end": "2024-01-02", "asof": "2024-12-31"}
COMPLETE = {"v": 1, "request_id": 1, "disposition": "completed", "ok": True, "run_id": "ABC123",
            "requested_symbols": 2, "received_symbols": 1, "missing_symbols": 1, "observations": 1,
            "http_attempts": 1, "elapsed_ms": 1}


def seed(db):
    with writable(db) as sql:
        for day in ("2023-12-29", "2024-01-01"):
            add(sql, BASE, day + "T05:00:00Z", 10000000000, 10500000001, 9900000000, 10100000000, 900000000000)
        # Same symbol and different mapping; it must never be selected as a fallback.
        add(sql, BASE | {"asof": "2024-10-31"}, "2024-01-02T05:00:00Z", 1, 1, 1, 1, 1)


def private_file(path, text):
    path.write_text(text)
    path.chmod(0o600)
    return path


class Terminal:
    def __init__(self, root, sock, *, viewing="market-collection-terminal", seed_db=True):
        self.root, self.db = root, root / "development.sqlite3"
        if not self.db.exists():
            subprocess.run([BIN / "market-storage", "init", "--db", self.db], env=ENV, check=True,
                           capture_output=True, timeout=5)
            if seed_db:
                seed(self.db)
        self.history = private_file(root / "historical-token", HISTORY)
        self.token = private_file(root / "collection-token", TOKEN)
        self.sock, self.viewing = sock, viewing

    def args(self):
        args = [BIN / self.viewing, "--port", str(self.port)]
        if self.viewing.startswith("market-history-") or self.viewing == EXE.name:
            args += ["--db", self.db, "--token-file", self.history]
        if self.viewing == EXE.name:
            args += ["--collection-token-file", self.token, "--socket", self.sock]
        return args

    @contextmanager
    def running(self, env=None, pass_fds=()):
        with reserve() as listener:
            self.port = listener.getsockname()[1]
        with subprocess.Popen(self.args(), env=ENV | (env or {}), cwd=self.root,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, pass_fds=pass_fds) as process:
            self.process = process
            try:
                def ready():
                    assert process.poll() is None, process.communicate()
                    try:
                        return self.http("/api/v1/health", token=None)[0] == 200
                    except ConnectionRefusedError:
                        return False
                wait_for(ready)
                yield self
            finally:
                if process.poll() is None:
                    process.terminate()
                try:
                    out, err = process.communicate(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.communicate()
                    raise
                assert process.returncode == 0, (out, err)
                for private in (str(self.root), HISTORY, TOKEN, KEY, SECRET):
                    assert private.encode() not in out + err

    @property
    def authority(self):
        return f"127.0.0.1:{self.port}"

    def http(self, path, body=None, *, method=None, token=TOKEN, headers=None):
        use = {"Authorization": "Bearer " + token} if token else {}
        if body is not None:
            use |= {"Origin": "http://" + self.authority, "Content-Type": "application/json"}
            if isinstance(body, dict):
                body = json.dumps(body).encode()
        with closing(http.client.HTTPConnection("127.0.0.1", self.port, timeout=4)) as conn:
            conn.request(method or ("POST" if body is not None else "GET"), path, body, use | (headers or {}))
            with conn.getresponse() as reply:
                return reply.status, reply.headers, reply.read(262_145)

    def op(self, route="job", body=None, status=200, **kwargs):
        code, headers, data = self.http(PREFIX + route, body, **kwargs)
        assert code == status, (route, code, data)
        assert headers.get("Cache-Control") == "no-store"
        assert headers.get("Access-Control-Allow-Origin") is None
        for private in (str(self.root), TOKEN, HISTORY, KEY, SECRET):
            assert private.encode() not in data
        return json.loads(data)

    def wait(self, state):
        def state_is():
            job = self.op()["job"]
            return job if job and job["state"] == state else None
        wait_for(state_is, seconds=7)
        return state_is()

    def ref(self, route, identifier="invented-1", status=202):
        return self.op(route, {"schema_version": 1, "submission_id": identifier}, status=status)


@contextmanager
def mock_peer(path, dispatch):
    commands = []

    class Handler(socketserver.BaseRequestHandler):
        def handle(self):
            self.request.settimeout(5)
            item = receive(self.request)
            commands.append(item)
            reply = dispatch(item)
            if reply is not None:
                self.request.sendall(frame(json.dumps(reply).encode()))
                self.request.shutdown(socket.SHUT_WR)

    with socketserver.ThreadingUnixStreamServer(str(path), Handler) as peer:
        worker = threading.Thread(target=peer.serve_forever, kwargs={"poll_interval": 0.02})
        worker.start()
        try:
            yield commands
        finally:
            peer.shutdown()
            worker.join()
    path.unlink()


def values(db):
    with closing(sqlite3.connect(db)) as sql:
        return sql.execute("SELECT open,high,low,close,volume FROM bars WHERE symbol='SYNTHA' AND asof='2024-12-31' "
                           "AND timestamp='2024-01-02T05:00:00Z'").fetchall()


EXPECTED = tuple(int(Decimal(n) * 10**8) for n in ("101.12345678", "102.12345678", "100.00000001",
                                                       "101.23456789", "12000"))


class CollectionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        workspace = tempfile.TemporaryDirectory(prefix="mt-cert-", dir="/tmp")
        cls.addClassCleanup(workspace.cleanup)
        cls.certdir = Path(workspace.name)
        certificates(cls.certdir)

    def setUp(self):
        workspace = tempfile.TemporaryDirectory(prefix="mt-", dir="/tmp")
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name)
        self.term = Terminal(self.root, self.root / "request.sock")

    def test_authority_and_strict_http(self):
        with self.term.running() as t:
            for key in (HISTORY, None, "c" * 64):
                t.op("jobs", SUBMISSION, status=401, token=key)
                t.op("import", {"schema_version": 1, "submission_id": "invented-1"}, status=401, token=key)
            self.assertEqual(t.http("/api/v1/history/symbols")[0], 401)
            self.assertEqual(t.http("/api/v1/history/analysis", token=TOKEN)[0], 401)
            # This composition never discloses one-minute history (WEB-007, WEB-008).
            for route in ("minute-bars", "minute-availability", "minute-analysis"):
                self.assertEqual(t.http("/api/v1/history/" + route, token=TOKEN)[0], 401)
                code, _, data = t.http("/api/v1/history/" + route, token=HISTORY)
                self.assertEqual((code, json.loads(data)["error"]["code"]), (403, "minute_history_disabled"))
            code, headers, _ = t.http("/api/v1/history/symbols", token=HISTORY)
            self.assertEqual((code, headers.get("Market-History-Capabilities")), (200, None))
            self.assertIsNone(headers.get("Market-History-Analysis-Capabilities"))
            for headers in ({"Origin": ""}, {"Origin": "http://localhost"}, {"Host": "localhost"}):
                t.op("jobs", SUBMISSION, status=400, headers=headers)
            t.op(headers={"Origin": "http://localhost"}, status=400)
            for method, route, status in (("GET", "jobs", 404), ("HEAD", "job", 405),
                                          ("OPTIONS", "jobs", 405), ("GET", "import", 404)):
                self.assertEqual(t.http(PREFIX + route, method=method)[0], status)
            for media in ("text/plain", "multipart/form-data", "application/json; charset=utf-8"):
                t.op("jobs", SUBMISSION, status=415, headers={"Content-Type": media})
            t.op("jobs", SUBMISSION, status=415, headers={"Content-Encoding": "gzip"})
            t.op("jobs?", SUBMISSION, status=400)
            invalid = [b"{}", b"[1]", b"\xff", b"{" + b" " * 2047, json.dumps(SUBMISSION)[:-1].encode()
                       + b',"\\u0061sof":"2024-12-31"}', json.dumps(SUBMISSION).encode() + b" {}"]
            for change in ({"asof": "2023-02-29"}, {"asof": "2400-01-01"}, {"symbol": "NO"}, {"schema_version": 2},
                           {"symbols": ["SYNTHA"] * 2}, {"symbols": [f"S{i}" for i in range(11)]},
                           {"symbols": ["a", "SYNTHB"]}, {"submission_id": "a" * 65}, {"submission_id": "a/b"},
                           {"end": "2025-01-08"}, {"end": "2023-12-31"}, {"end": "0001-01-01"}, {"asof": None}):
                invalid.append(SUBMISSION | change)
            for body in invalid:
                t.op("jobs", body, status=400)
            body = json.dumps(SUBMISSION).encode()
            base = (f"POST {PREFIX}jobs HTTP/1.1\r\nHost: {t.authority}\r\nOrigin: http://{t.authority}\r\n"
                    f"Authorization: Bearer {TOKEN}\r\nContent-Type: application/json\r\n").encode()
            length = f"Content-Length: {len(body)}\r\n".encode()
            for fields, content, status in (
                (length + f"Authorization: Bearer {TOKEN}\r\n".encode(), body, 401),
                (length + f"Origin: http://{t.authority}\r\n".encode(), body, 400),
                (length + length, body, 400), (length + b"Content-Length: 2\r\n", body, 400),
                (b"Transfer-Encoding: chunked\r\n", b"%x\r\n" % len(body) + body + b"\r\n0\r\n\r\n", 400),
                (length + b"Expect: 100-continue\r\n", body, 400), (b"Content-Length: 2049\r\n", b"", 413),
                (b"", body, 400),
            ):
                self.assertEqual(raw(t.port, base + fields + b"\r\n" + content, "POST")[0], status)
            self.assertIsNone(t.op()["job"])
            t.op("check-service", {"schema_version": 1}, status=202)
            wait_for(lambda: t.op()["service"] == "unavailable")
            t.op("jobs", SUBMISSION, status=202)
            t.wait("collection_outcome_unknown")

    def test_duplicate_unknown_busy_and_no_replay(self):
        release = threading.Event()
        def dispatch(item):
            if len(commands) == 1:
                release.wait(4)
                return None
            return {"v": 1, "request_id": 1, "ok": False, "disposition": "failed", "category": "busy"}

        with mock_peer(self.term.sock, dispatch) as commands:
            with self.term.running() as t:
                self.assertEqual(t.op()["service"], "unchecked")
                self.assertEqual(commands, [])
                t.op("jobs", SUBMISSION, status=202)
                wait_for(lambda: len(commands) == 1)
                self.assertEqual(t.op("jobs", SUBMISSION)["job"]["submission_id"], "invented-1")
                for change in ({"submission_id": "invented-2"}, {"asof": "2024-12-30"}):
                    t.op("jobs", SUBMISSION | change, status=409)
                t.ref("acknowledge", status=409)
                self.assertEqual(t.http("/api/v1/health", token=None)[0], 200)
                self.assertEqual(t.http("/api/v1/history/symbols", token=HISTORY)[0], 200)
                release.set()
                self.assertEqual(t.wait("collection_outcome_unknown")["received_symbols"], 0)
                t.op("jobs", SUBMISSION | {"submission_id": "invented-2"}, status=409)
                t.ref("import", status=409)
                t.ref("acknowledge", status=200)
                self.assertEqual(t.op("jobs", SUBMISSION, status=409)["error"]["code"], "retired")
                t.op("jobs", SUBMISSION | {"submission_id": "invented-2"}, status=202)
                self.assertEqual(t.wait("collection_failed")["category"], "busy")
            with self.term.running() as t:
                self.assertIsNone(t.op()["job"])
                self.assertEqual(len(commands), 2)

    def test_tls_export_denial_busy_corruption_then_exact_import(self):
        before = self.term.db.read_bytes()
        service_dir = self.root / "isolated"
        service_dir.mkdir(mode=0o700)
        with server(self.certdir) as tls:
            tls.certificate_dir = self.certdir
            fx = Fixture(service_dir, tls, max_symbols=2, attempts_per_minute=1)
            self.term.sock = fx.socket
            fx.route(response(PAGE))
            with self.term.running() as t:
                with fx.running():
                    t.op("check-service", {"schema_version": 1}, status=202)
                    wait_for(lambda: t.op()["export_policy"] == "disabled")
                    t.op("jobs", SUBMISSION | {"symbols": ["SYNTHA", "SYNTHB", "SYNTHC"]}, status=202)
                    self.assertEqual(t.wait("collection_failed")["category"], "invalid_request")
                    t.ref("acknowledge", status=200)
                    item = SUBMISSION | {"submission_id": "invented-2"}
                    t.op("jobs", item, status=202)
                    self.assertEqual(t.wait("collection_completed")["missing_symbols"], 1)
                    t.ref("import", "invented-2")
                    t.wait("awaiting_export_authorization")
                    self.assertEqual(t.db.read_bytes(), before)
                fx.policy["export"] = True  # Only this disposable fixture.
                with fx.running():
                    archive = fx.runs()[0] / "bars.csv"
                    saved = archive.read_bytes()
                    archive.write_bytes(saved + b"invalid\n")
                    t.ref("import", "invented-2")
                    self.assertEqual(t.wait("import_failed")["category"], "export_failed")
                    self.assertEqual(t.db.read_bytes(), before)
                    archive.write_bytes(saved)
                    with closing(sqlite3.connect(t.db)) as sql:
                        sql.execute("BEGIN IMMEDIATE")
                        t.ref("import", "invented-2")
                        self.assertEqual(t.wait("import_failed")["category"], "database_busy")
                    t.ref("import", "invented-2")
                    self.assertEqual(t.wait("import_completed")["new_bars"], 1)
                    self.assertEqual(values(t.db), [EXPECTED])
                    self.assertEqual(t.ref("import", "invented-2", 200)["job"]["new_bars"], 1)
                    t.ref("acknowledge", "invented-2", 200)
                    t.op("jobs", SUBMISSION | {"submission_id": "invented-3"}, status=202)
                    self.assertEqual(t.wait("collection_failed")["category"], "rate_limited")
            self.assertEqual(len(tls.requests), 1)

    def test_export_mismatch_and_conflict_rollback(self):
        variants = (("source_run_id", "NOPE12"), ("feed", "iex"), ("asof", "2024-12-30"),
                    ("observation_count", 2), ("timestamp", "2024-01-03T05:00:00Z"), ("symbol", "SYNTHC"),
                    ("digest", "0" * 64))
        payload = sample()
        def dispatch(item):
            return COMPLETE if item["op"] == "collect" else payload
        with mock_peer(self.term.sock, dispatch) as commands, self.term.running() as t:
            before = t.db.read_bytes()
            t.op("jobs", SUBMISSION, status=202)
            t.wait("collection_completed")
            for field, value in variants:
                payload = sample()
                if field == "timestamp":
                    payload["csv"] = payload["csv"].replace("2024-01-02T05:00:00Z", value)
                elif field == "symbol":
                    payload["csv"] = payload["csv"].replace("SYNTHA", value)
                elif field != "digest":
                    payload["dataset"][field] = value
                signed(payload)
                if field == "digest":
                    payload["dataset_sha256"] = value
                t.ref("import")
                self.assertEqual(t.wait("import_failed")["category"], "invalid_export", field)
                self.assertEqual(t.db.read_bytes(), before)
            payload = sample()
            t.ref("import")
            t.wait("import_completed")
            t.ref("acknowledge", status=200)
            t.op("jobs", SUBMISSION | {"submission_id": "again"}, status=202)
            t.wait("collection_completed")
            t.ref("import", "again")
            self.assertTrue(t.wait("import_completed")["already_imported"])
            t.ref("acknowledge", "again", 200)
            before = t.db.read_bytes()
            payload = sample()
            line = payload["csv"].splitlines()[1]
            payload["csv"] += line.replace("SYNTHA", "SYNTHB") + "\n"
            payload["csv"] = payload["csv"].replace("101.12345678", "101.12345679")
            payload["dataset"]["observation_count"] = 2
            COMPLETE.update(received_symbols=2, missing_symbols=0, observations=2)
            self.addCleanup(COMPLETE.update, received_symbols=1, missing_symbols=1, observations=1)
            signed(payload)
            t.op("jobs", SUBMISSION | {"submission_id": "conflicting"}, status=202)
            t.wait("collection_completed")
            t.ref("import", "conflicting")
            self.assertEqual(t.wait("import_failed")["category"], "observation_conflict")
            self.assertEqual(t.db.read_bytes(), before)
            self.assertEqual(len([item for item in commands if item["op"] == "collect"]), 3)

    def test_read_only_and_dependency_boundaries(self):
        for name in ("market-history-server", "market-history-terminal", "market-server", "market-terminal"):
            with Terminal(self.root, self.term.sock, viewing=name).running() as t:
                self.assertEqual(t.http(PREFIX + "status")[0], 404)
                self.assertEqual(t.http(PREFIX + "jobs", SUBMISSION)[0], 413)
                self.assertEqual(t.http("/api/v1/sync/status")[0], 404)
                self.assertEqual(t.http("/api/v1/sync/plan", SUBMISSION)[0], 413)
        for name in (EXE.name, "market-history-server", "market-history-terminal", "market-server", "market-terminal"):
            symbols = subprocess.check_output(["nm", str(BIN / name)])
            elf = subprocess.check_output(["readelf", "-d", str(BIN / name)])
            self.assertNotIn(b"libcurl", elf)
            for forbidden in (b"alpaca__https", b"data_access__worker", b"data_access__service", b"alpaca__collector",
                              b"alpaca__sync", b"alpaca__credentials"):
                self.assertNotIn(forbidden, symbols)
            self.assertEqual(b"data_access__client__exchange" in symbols, name == EXE.name)
            self.assertEqual(b"market__collection__build" in symbols, name == EXE.name)

    def test_reader_snapshot_during_same_process_writer_open(self):
        events, notify = os.pipe()
        release, send = os.pipe()
        for fd in (events, notify, release, send):
            self.addCleanup(os.close, fd)
        env = {"LD_PRELOAD": str(ROOT / "build/obj/market_collection_terminal/collection_audit.so"),
               "COLLECTION_AUDIT_EVENTS": str(notify), "COLLECTION_AUDIT_RELEASE": str(release)}

        def event(expected):
            self.assertEqual(select.select([events], [], [], 4)[0], [events])
            self.assertEqual(os.read(events, 1), expected)

        def dispatch(item):
            return COMPLETE if item["op"] == "collect" else sample()

        with mock_peer(self.term.sock, dispatch), self.term.running(env, (notify, release)) as t, ThreadPoolExecutor(1) as pool:
            t.op("jobs", SUBMISSION, status=202)
            t.wait("collection_completed")
            snapshot = pool.submit(t.http, availability(), token=HISTORY)
            try:
                event(b"H")  # sqlite3_step returned the row and still holds its read lock.
                t.ref("import")
                event(b"W")  # The writer already ran the waited-child header guard.
                event(b"M")
                event(b"C")  # Commit must time out without the reader releasing its lock.
                self.assertEqual(t.wait("import_failed")["category"], "database_busy")
                self.assertEqual(t.http("/api/v1/health", token=None)[0], 200)
                self.assertEqual(values(t.db), [])
            finally:
                os.write(send, b"G")
            status, _, data = snapshot.result(timeout=4)
            self.assertEqual((status, json.loads(data)["observation_count"]), (200, "2"))
            t.ref("import")
            event(b"W")
            event(b"M")
            event(b"C")
            t.wait("import_completed")
            self.assertEqual(json.loads(t.http(availability(), token=HISTORY)[2])["observation_count"], "3")

    def test_shutdown_drains_one_admitted_collection(self):
        release = threading.Event()
        def dispatch(_):
            release.wait(6)
            return COMPLETE
        with mock_peer(self.term.sock, dispatch) as commands:
            with self.term.running() as t:
                try:
                    t.op("jobs", SUBMISSION, status=202)
                    wait_for(lambda: len(commands) == 1)
                    t.process.terminate()
                    def listener_closed():
                        try:
                            with socket.create_connection(("127.0.0.1", t.port), timeout=0.2):
                                return False
                        except ConnectionRefusedError:
                            return True
                    wait_for(listener_closed)
                    self.assertIsNone(t.process.poll())
                finally:
                    release.set()
                self.assertEqual(t.process.wait(timeout=4), 0)
            self.assertEqual(len(commands), 1)

    def test_private_distinct_tokens(self):
        t = self.term
        t.port = 8080
        for text, mode in ((HISTORY, 0o600), (TOKEN, 0o644), (TOKEN + "xx", 0o600)):
            private_file(t.token, text).chmod(mode)
            result = subprocess.run(t.args(), cwd=self.root, env=ENV, capture_output=True, timeout=3)
            self.assertEqual(result.returncode, 1)
            self.assertNotIn(str(self.root).encode(), result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)