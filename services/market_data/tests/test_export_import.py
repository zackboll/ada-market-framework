# SPDX-License-Identifier: Apache-2.0
"""Invented observations only; independent framing, SHA-256 and SQLite oracles."""

import contextlib
import copy
from datetime import date, timedelta
from decimal import Decimal
import hashlib
import json
import os
from pathlib import Path
import socket
import sqlite3
import struct
import subprocess
import tempfile
import unittest
from urllib.parse import urlencode

from test_data_access import BIN, KEY, PAGE, REQUEST, SECRET, Fixture, certificates, frame, request, response, server

STORAGE = BIN / "market-storage"
HEADER = "symbol,timestamp,open,high,low,close,volume,source,feed,adjustment\n"
EXAMPLE = "SYNTHA,2024-01-02T05:00:00Z,101.12345678,102.12345678,100.00000001,101.23456789,12000.00000000,alpaca,sip,raw\n"
RUN = "ABC123"
ENV = {"PATH": os.defpath, "LC_ALL": "C"}


def digest(data):
    return hashlib.sha256(data.encode() if isinstance(data, str) else data).hexdigest()


def canonical(obj):
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=True)


def signed(payload):
    payload["dataset"]["normalized_csv_sha256"] = digest(payload["csv"])
    payload["dataset_sha256"] = digest(canonical(payload["dataset"]))
    return payload


def sample():
    return signed({"v": 1, "request_id": 1, "ok": True, "disposition": "dataset_exported",
                   "verified_at": "2025-01-02T00:00:00Z", "csv": HEADER + EXAMPLE,
                   "dataset": {"kind": "market-normalized-export", "export_schema_version": 1,
                               "export_parser": "market-normalized-export/1+sparrow_json/1.0.0",
                               "provider": "alpaca", "source_run_id": RUN, "source_manifest_sha256": "a" * 64,
                               "source_manifest_schema_version": 1,
                               "source_parser": "alpaca-stock-bars/1+sparrow_json/1.0.0",
                               "source_build": "market-alpaca/invented", "started_at": "2025-01-01T00:00:00Z",
                               "retrieved_at": "2025-01-01T01:00:00Z", "page_count": 1, "observation_count": 1,
                               "feed": "sip", "adjustment": "raw", "timeframe": "1Day", "currency": "USD",
                               "asof": "2024-12-31", "normalized_csv_sha256": ""}})


def export_request(run):
    return {"v": 1, "op": "export_dataset", "run_id": run}


def import_args(db, sock, run):
    return [STORAGE, "import-export", "--db", db, "--socket", sock, "--run-id", run]


class ExportImport(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        certdir = tempfile.TemporaryDirectory(prefix="mdxtls-", dir="/tmp")
        cls.addClassCleanup(certdir.cleanup)
        cls.certdir = Path(certdir.name)
        certificates(cls.certdir)

    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="mdx-", dir="/tmp")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.db = self.root / "history.sqlite3"
        self.storage("init", "--db", self.db, out="schema_version=1")

    def check_cli(self, result, status, out="", error=None):
        diagnostics = result.stdout + result.stderr
        for private in (KEY, SECRET, str(self.root), "101.12345678", "9999999999.99999999", "synthetic-token"):
            self.assertNotIn(private, diagnostics)
        self.assertEqual(result.returncode, status, result.stderr)
        self.assertEqual(result.stdout.strip(), out)
        self.assertEqual(result.stderr.strip(), "market-storage: " + error if error else "")

    def storage(self, *args, status=0, out="", error=None):
        result = subprocess.run([STORAGE, *args], text=True, capture_output=True, timeout=15, env=ENV)
        self.check_cli(result, status, out, error)

    def fetch(self, sock, run, db=None, **expect):
        self.storage(*import_args(db or self.db, sock, run)[1:], **expect)

    @contextlib.contextmanager
    def fixture(self, **policy):
        with server(self.certdir) as tls:
            tls.certificate_dir = self.certdir
            yield Fixture(self.root, tls, **policy)

    def mock(self, payload, db=None, run=RUN, frame_size=None, **expect):
        """A fresh local peer receives exactly one request; no implicit retry or fallback."""
        sock = self.root / "mock.sock"
        raw = payload if isinstance(payload, bytes) else canonical(payload).encode()
        with socket.socket(socket.AF_UNIX) as listener:
            listener.bind(str(sock))
            listener.listen(1)
            listener.settimeout(5)
            with subprocess.Popen(import_args(db or self.db, sock, run), stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, env=ENV) as client:
                try:
                    peer, _ = listener.accept()
                    with peer, peer.makefile("rb") as reader:
                        peer.settimeout(5)
                        size, = struct.unpack(">I", reader.read(4))
                        self.assertEqual(json.loads(reader.read(size)), export_request(run))
                        self.assertEqual(reader.read(1), b"")
                        peer.sendall(frame(raw) if frame_size is None else struct.pack(">I", frame_size))
                        peer.shutdown(socket.SHUT_WR)
                    out, err = client.communicate(timeout=5)
                    self.check_cli(subprocess.CompletedProcess([], client.returncode, out, err), **expect)
                    listener.setblocking(False)
                    with self.assertRaises(BlockingIOError):
                        listener.accept()
                finally:
                    if client.poll() is None:
                        client.kill()
            sock.unlink()

    def oracle(self, payload, links=1, datasets=1):
        meta = payload["dataset"]
        expected = []
        for line in payload["csv"].splitlines()[1:]:
            sym, stamp, *fields = line.split(",")
            expected.append(("alpaca", sym, "sip", "raw", "1Day", "USD", meta["asof"], stamp,
                             *(int(Decimal(n) * 100_000_000) for n in fields[:5])))
        with contextlib.closing(sqlite3.connect(self.db)) as sql:
            self.assertEqual(sql.execute("PRAGMA user_version").fetchone(), (1,))
            self.assertEqual(sql.execute("SELECT count(*) FROM datasets").fetchone(), (datasets,))
            actual = sql.execute("SELECT provider,symbol,feed,adjustment,timeframe,currency,asof,timestamp,"
                                 "open,high,low,close,volume FROM bars ORDER BY symbol,timestamp").fetchall()
            self.assertEqual(actual, expected)
            self.assertEqual(sql.execute("SELECT count(*) FROM dataset_bars").fetchone(), (len(expected) * links,))
            self.assertEqual(sql.execute("SELECT run_id,parser,build,manifest_schema,started_at,retrieved_at,"
                                         "page_count,row_count,manifest FROM datasets WHERE digest=?",
                                         (payload["dataset_sha256"],)).fetchone(),
                             ("run-" + meta["source_run_id"], meta["export_parser"], meta["source_build"], 1,
                              meta["started_at"], meta["retrieved_at"], meta["page_count"], len(expected),
                              canonical(meta).encode()))

    def test_round_trip_legacy_provenance_and_restarts(self):
        with self.fixture(export=True) as fx:
            fx.route(response(PAGE.replace(b"null", b'"synthetic-token"')))
            fx.route(response(PAGE.replace(b"SYNTHA", b"SYNTHB")), "synthetic-token")
            with fx.running():
                status = fx.cli("status")
                self.assertTrue(status["export_enabled"])
                run = fx.raw(REQUEST)["run_id"]
                payload = fx.raw(export_request(run))
                archive = fx.runs()[0]
                manifest_bytes = (archive / "manifest.json").read_bytes()
                manifest = json.loads(manifest_bytes)
                meta = payload["dataset"]
                self.assertEqual(payload["csv"].encode(), (archive / "bars.csv").read_bytes())
                self.assertEqual(meta["normalized_csv_sha256"], digest(payload["csv"]))
                self.assertEqual(meta["source_manifest_sha256"], digest(manifest_bytes))
                self.assertEqual(payload["dataset_sha256"], digest(canonical(meta)))
                self.assertNotEqual(payload["dataset_sha256"], digest(manifest_bytes))
                for target, source in (("source_parser", "parser"), ("source_build", "build"),
                                       ("source_manifest_schema_version", "schema_version"),
                                       ("started_at", "started_at"), ("retrieved_at", "retrieved_at"),
                                       ("page_count", "page_count"), ("observation_count", "row_count")):
                    self.assertEqual(meta[target], manifest[source])
                self.assertEqual((meta["page_count"], meta["observation_count"]), (2, 2))
                for denied in (KEY, SECRET, str(self.root), "synthetic-token", "configuration", "per_symbol"):
                    self.assertNotIn(denied, canonical(payload))
                legacy = fx.cli("export", run)
                self.assertEqual(legacy["csv"], payload["csv"])
                self.assertEqual(legacy["observations"], 2)
                self.assertNotIn("dataset", legacy)
                self.fetch(fx.socket, run, out="disposition=imported bars=2 new_bars=2")
                self.oracle(payload)
                self.fetch(fx.socket, run, out="disposition=already_imported bars=2 new_bars=0")
                original_first = self.root / "original.sqlite3"
                self.storage("init", "--db", original_first, out="schema_version=1")
                self.storage("import", "--db", original_first, "--dataset", archive,
                             out="disposition=imported bars=2 pages=2 new_bars=2 missing_symbols=0")
                self.fetch(fx.socket, run, original_first, out="disposition=imported bars=2 new_bars=0")
                with contextlib.closing(sqlite3.connect(original_first)) as sql:
                    self.assertEqual(dict(sql.execute("SELECT digest,count(*) FROM dataset_bars GROUP BY digest")),
                                     {digest(manifest_bytes): 2, payload["dataset_sha256"]: 2})
                for symbol in ("SYNTHA", "SYNTHB"):
                    args = ("query", "--db", self.db, "--provider", "alpaca", "--symbol", symbol,
                            "--feed", "sip", "--adjustment", "raw", "--timeframe", "1Day", "--currency", "USD",
                            "--asof", "2024-12-31", "--start", "2024-01-02T00:00:00Z", "--end", "2024-01-02T23:59:59Z")
                    result = subprocess.check_output([STORAGE, *args, "--csv"], env=ENV, timeout=10).decode()
                    self.assertEqual(result, HEADER + EXAMPLE.replace("SYNTHA", symbol))
                    self.storage(*args[:-6], "--asof", "2024-12-30", *args[-4:], out="bars=0")
            with fx.running():
                again = fx.raw(export_request(run))
                self.assertNotEqual(again["request_id"], payload["request_id"])
                self.assertEqual(again["dataset_sha256"], payload["dataset_sha256"])
                self.assertEqual(again["dataset"], meta)
                self.fetch(fx.socket, run, out="disposition=already_imported bars=2 new_bars=0")
                self.fetch(fx.socket, "XXXXXX", status=9, error="export_unavailable")
                raw_page = next((archive / "raw").iterdir())
                raw = raw_page.read_bytes()
                raw_page.chmod(0o644)
                self.fetch(fx.socket, run, status=9, error="export_unavailable")
                raw_page.chmod(0o600)
                raw_page.write_bytes(raw + b" ")
                self.fetch(fx.socket, run, status=9, error="export_unavailable")
                raw_page.write_bytes(raw)
                (archive / "manifest.json").write_text("{}")
                self.fetch(fx.socket, run, status=9, error="export_unavailable")
            fx.policy["export"] = False
            with fx.running():
                self.fetch(fx.socket, run, status=6, error="export_disabled")
            self.assertEqual((len(fx.tls.requests), fx.tls.accepted), (2, 2))
            self.oracle(payload)

    def test_daily_exports_refuse_minute_archive(self):
        with self.fixture(export=True) as fx:
            fx.route(response(PAGE))
            with fx.running():
                daily = fx.raw(REQUEST)["run_id"]
                self.assertTrue(fx.raw({"v": 1, "op": "export", "run_id": daily})["ok"])
                self.assertTrue(fx.raw(export_request(daily))["ok"])
                archive, = fx.runs()
                # Turn this private invented fixture into a fully verified
                # minute archive without asking the worker to collect minutes.
                manifest = json.loads((archive / "manifest.json").read_bytes())
                manifest["schema_version"] = 2
                manifest["parser"] = "alpaca-stock-bars/2+sparrow_json/1.0.0"
                manifest["configuration"]["schema_version"] = 2
                manifest["configuration"]["request"].update(timeframe="1Min", end="2024-01-02T05:00:00Z")
                (archive / "manifest.json").write_text(canonical(manifest), encoding="ascii")
                self.storage("import", "--db", self.db, "--dataset", archive,
                             out="disposition=imported bars=1 pages=1 new_bars=1 missing_symbols=1")
                for op in ("export", "export_dataset"):
                    with self.subTest(op=op):
                        rejected = fx.raw({"v": 1, "op": op, "run_id": daily})
                        self.assertFalse(rejected["ok"], "minute archive escaped daily export")
                        self.assertEqual(rejected["category"], "run_unavailable")
                        self.assertNotIn("csv", rejected)
                self.assertEqual(fx.raw(dict(REQUEST, timeframe="1Min"))["category"], "invalid_request")
                self.assertEqual(fx.raw(dict(REQUEST, start="2024-01-02T05:00:00Z"))["category"], "invalid_request")
            self.assertEqual((len(fx.tls.requests), fx.tls.accepted), (1, 1))

    def test_maximum_legitimate_payload(self):
        with self.fixture(export=True) as fx:
            symbols = ["S" * 31 + str(i) for i in range(10)]
            limit = "9999999999.99999999"
            last = date(2024, 1, 1) + timedelta(days=299)
            rows = [('{"t":"%sT05:00:00Z","o":%s,"h":%s,"l":%s,"c":%s,"v":9999999999,"n":1,"vw":%s}' %
                     (date(2024, 1, 1) + timedelta(days=i), limit, limit, limit, limit, limit)) for i in range(300)]
            bars = ",".join(f'"{sym}":[{",".join(rows)}]' for sym in symbols)
            body = ('{"bars":{' + bars + '},"next_page_token":null}').encode()
            target = "/v2/stocks/bars?" + urlencode(dict(symbols=",".join(symbols), timeframe="1Day",
                start="2024-01-01T00:00:00Z", end=f"{last}T23:59:59Z", feed="sip", adjustment="raw",
                asof="2024-12-31", currency="USD", sort="asc", limit=3000))
            fx.tls.routes[target.encode()] = response(body)
            with fx.running():
                result = fx.raw(dict(REQUEST, symbols=symbols, start="2024-01-01", end=str(last)))
                self.assertEqual(result.get("observations"), 3000, result)
                run = result["run_id"]
                # Exercise the longest supported build identifier as well.
                manifest = fx.runs()[0] / "manifest.json"
                data = json.loads(manifest.read_bytes())
                data["build"] = "market-alpaca/".ljust(256, "x")
                manifest.write_text(canonical(data) + "\n")
                with fx.connect() as sock, sock.makefile("rb") as reader:
                    request(sock, export_request(run))
                    wire_size, = struct.unpack(">I", reader.read(4))
                    self.assertLess(wire_size, 515_000)
                    payload = json.loads(reader.read(wire_size))
                    self.assertFalse(reader.read(1))
                self.assertEqual(payload["dataset"]["source_build"], data["build"])
                self.assertEqual(len(payload["csv"]), len(HEADER) + 3000 * 169)
                self.assertEqual(wire_size, len(canonical(payload)))
                print(f"Maximum synthetic export: {wire_size} wire bytes for 3000 observations")
                self.fetch(fx.socket, run, out="disposition=imported bars=3000 new_bars=3000")
                self.oracle(payload)
            self.assertEqual((len(fx.tls.requests), fx.tls.accepted), (1, 1))

    def test_invalid_payload_does_not_touch_database(self):
        before = self.db.read_bytes()
        bad = [b"{", b"[]", b'{"v":1}']
        valid = canonical(sample()).encode()
        bad.extend((valid.replace(b'"ok":true', b'"ok":true,"\\u006fk":true'),
                    valid.replace(b'"feed":"sip"', b'"feed":"sip","\\u0066eed":"sip"'),
                    valid.replace(b'"page_count":1', b'"other":1')))
        for key, value in (("request_id", False), ("request_id", 0), ("ok", "true"), ("csv", []),
                           ("verified_at", "2025-01-02T00:00:00+00:00"), ("dataset_sha256", "0" * 64),
                           ("dataset_sha256", "A" * 64), ("extra", 1), ("disposition", "exported")):
            bad.append(dict(sample(), **{key: value}))
        for key, value in (("source_run_id", "XYZ999"), ("source_parser", "other"),
                           ("source_build", "market-alpaca/../../private"),
                           ("source_manifest_sha256", "G" * 64), ("source_manifest_schema_version", 2),
                           ("page_count", 11), ("page_count", "1"), ("page_count", 1.0), ("observation_count", 2),
                           ("observation_count", 3001), ("feed", "iex"), ("currency", "EUR"),
                           ("asof", "2024-02-30"), ("started_at", "2025-01-02T00:00:00Z"),
                           ("retrieved_at", "2025-01-01T01:00:00.0Z"), ("extra", 1)):
            obj = sample()
            obj["dataset"][key] = value
            bad.append(signed(obj))
        for old, new in (("open", "Open"), ("SYNTHA", "bad"), ("05:00:00Z", "05:00:60Z"),
                         ("101.12345678", "101.123456789"), ("102.12345678", "100.00000001"),
                         ("100.00000001", "0.00000000"), ("12000.00000000", "-1.00000000"),
                         ("alpaca,sip,raw", "alpaca,iex,raw"), ("\n", "\r\n"),
                         ("12000.00000000", "12000")):
            bad.append(signed(dict(sample(), csv=sample()["csv"].replace(old, new))))
        doubled = dict(sample(), csv=HEADER + EXAMPLE * 2)
        doubled["dataset"]["observation_count"] = 2
        bad.extend((signed(doubled), dict(sample(), csv=HEADER + EXAMPLE.replace("12000", "12001"))))
        for index, obj in enumerate(bad):
            with self.subTest(index=index):
                self.mock(obj, status=7, error="invalid_export")
        self.mock(b"", frame_size=1_048_577, status=7, error="invalid_export")
        self.assertEqual(self.db.read_bytes(), before)
        self.assertFalse(self.db.with_name(self.db.name + "-journal").exists())
        for obj in (dict(sample(), v=2), {"v": 1, "request_id": 1, "ok": False, "disposition": "failed",
                                          "category": "invalid_request"}):
            self.mock(obj, status=8, error="unsupported_export_contract (service upgrade may be required)")
        revised = sample()
        revised["dataset"]["export_schema_version"] = 2
        self.mock(signed(revised), status=8, error="unsupported_export_contract (service upgrade may be required)")

    def test_sqlite_conflict_overlap_identity_and_failures(self):
        self.fetch(self.root / "absent.sock", RUN, status=5, error="service_unavailable")
        self.fetch(self.root / "absent.sock", "../bad", status=2, error="invalid_arguments (see --help)")
        missing = self.root / "missing.sqlite3"
        self.mock(sample(), db=missing, status=1, error="database_operation_failed")
        self.assertFalse(missing.exists())
        unsafe = self.root / "unsafe"
        unsafe.mkdir(mode=0o755)
        self.mock(sample(), db=unsafe / "unsafe.sqlite3", status=1, error="unsafe_database_path")
        self.db.chmod(0o400)
        self.mock(sample(), status=1, error="database_operation_failed")
        self.db.chmod(0o600)
        with contextlib.closing(sqlite3.connect(self.db)) as sql:
            sql.execute("BEGIN IMMEDIATE")
            self.mock(sample(), status=4, error="database_busy")
        self.mock({"v": 1, "request_id": 1, "ok": False, "disposition": "failed", "category": "busy"},
                  status=4, error="service_busy")
        payload = sample()
        payload["csv"] = payload["csv"].replace("12000.00000000", "12000.00000001")
        signed(payload)
        self.mock(payload, status=0, out="disposition=imported bars=1 new_bars=1")
        reencoded = dict(payload, request_id=999, verified_at="2025-01-03T00:00:00Z")
        self.mock(json.dumps(reencoded, indent=2, sort_keys=True).encode(), status=0,
                  out="disposition=already_imported bars=1 new_bars=0")
        overlap = copy.deepcopy(payload)
        overlap["dataset"]["source_manifest_sha256"] = "b" * 64
        self.mock(signed(overlap), status=0, out="disposition=imported bars=1 new_bars=0")
        conflict = copy.deepcopy(overlap)
        conflict["dataset"]["source_manifest_sha256"] = "c" * 64
        conflict["dataset"]["observation_count"] = 2
        conflict["csv"] = HEADER + EXAMPLE.replace("SYNTHA", "SYNTH0") + EXAMPLE.replace("12000", "12001")
        self.mock(signed(conflict), status=3, error="conflicting_observation")
        self.oracle(payload, links=2, datasets=2)
        variant = copy.deepcopy(payload)
        variant["dataset"]["source_manifest_sha256"] = "d" * 64
        variant["dataset"]["asof"] = "2024-12-30"
        self.mock(signed(variant), status=0, out="disposition=imported bars=1 new_bars=1")
        self.storage("summary", "--db", self.db, out="datasets=3 bars=2 series=2 symbols=1")

    @unittest.skipUnless(os.environ.get("MARKET_TEST_LEGACY_BIN"), "optional reviewed baseline binaries")
    def test_actual_previous_client_and_service(self):
        legacy = Path(os.environ["MARKET_TEST_LEGACY_BIN"])
        with self.fixture(export=True) as fx:
            fx.route(response(PAGE))
            with fx.running(legacy / "market-data-service-tls-test"):
                run = fx.raw(REQUEST)["run_id"]
                self.fetch(fx.socket, run, status=8,
                           error="unsupported_export_contract (service upgrade may be required)")
            with fx.running():
                old = legacy / "market-data-request"
                for args in (("status",), ("export", run)):
                    result = json.loads(subprocess.check_output([old, "--socket", fx.socket, *args], env=ENV, timeout=5))
                    self.assertTrue(result["ok"])
                    if args[0] == "export":
                        self.assertEqual(result["csv"], HEADER + EXAMPLE)
                self.fetch(fx.socket, run, out="disposition=imported bars=1 new_bars=1")
            self.assertEqual(len(fx.tls.requests), 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)