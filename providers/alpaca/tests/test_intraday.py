# SPDX-License-Identifier: Apache-2.0
"""Independent datetime, Decimal, archive and SQLite checks; no network."""

import contextlib
import copy
import csv
import datetime as dt
from decimal import Decimal
import hashlib
import io
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unittest
from urllib.parse import parse_qs

ROOT = Path(__file__).resolve().parents[3]
BIN = ROOT / "build/bin"
UTC = dt.timezone.utc
MINUTE = dt.timedelta(minutes=1)
FIRST = "2024-01-02T05:00:00Z"
LAST = "2024-01-02T21:01:00Z"
WALL = "2024-01-02 21:02:00"
MAPPING = "2024-01-02"
HEADER = "symbol,timestamp,open,high,low,close,volume,source,feed,adjustment\n"
FIELDS = ("o", "h", "l", "c", "v")
KEY = ("provider", "symbol", "feed", "adjustment", "timeframe", "currency", "asof", "timestamp")


def stamp(value):
    return dt.datetime.fromisoformat(value.replace("Z", "+00:00"))


def utc(value):
    return value.astimezone(UTC).isoformat().replace("+00:00", "Z")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encoded(data):
    return json.dumps(data, separators=(",", ":")).encode("ascii")


def call(name, *args, status=0, timezone="UTC", stdin=None):
    # Do not inherit provider credentials, proxy settings, or loader hooks.
    result = subprocess.run([BIN / name, *map(str, args)], input=stdin, text=True, capture_output=True, timeout=60,
                            env={"TZ": timezone, "LC_ALL": "C", "PATH": os.defpath})
    assert result.returncode == status, (name, args[:5], result.returncode, result.stdout, result.stderr)
    if not status:
        assert not result.stderr, result.stderr
    return result


def request(profile="1Min", first=FIRST, last=LAST, symbols=("SYNTHB", "SYNTHA", "SYNTHE", "SYNTHM"),
            asof=MAPPING, limit=2, **bounds):
    return dict(schema_version={"1Min": 2, "1Day": 1}[profile], provider="alpaca",
                endpoint="https://data.alpaca.markets/v2/stocks/bars",
                request=dict(symbols=list(symbols), timeframe=profile, start=first, end=last,
                             feed="sip", adjustment="raw", asof=asof, currency="USD", sort="asc", limit=limit),
                bounds=dict(dict(max_pages=20, max_bars=10000, max_response_bytes_per_page=1048576,
                                 max_attempts_per_page=3, request_timeout_seconds=10, run_timeout_seconds=120,
                                 min_request_interval_milliseconds=0), **bounds))


def bar(label, **overrides):
    return dict(dict(t=label, o="1.2345678912e2", h="124.00000000", l="123.00000001",
                     c="123.45678912", v="12345", n="9007199254740993", vw="123.5"), **overrides)


def page(groups=None, token=None, **extras):
    # Use literal number lexemes rather than floats. Python decodes these
    # independently later; exact raw bytes are also checked after collection.
    bars = ",".join(json.dumps(symbol) + ":[" + ",".join(
        "{" + ",".join(json.dumps(k) + ":" + (json.dumps(v) if k == "t" else v) for k, v in row.items()) + "}"
        for row in rows) + "]" for symbol, rows in (groups or {}).items())
    return (b' {"bars":{' + bars.encode("ascii") + b'},' + encoded(dict(next_page_token=token, **extras))[1:]
            + b"\r\n")


def fixtures(directory, req, pages):
    directory.mkdir(mode=0o700, parents=True)
    config = directory / "request.json"
    config.write_bytes(b" \n" + json.dumps(req, indent=2).encode("ascii") + b"\r\n")
    files = []
    for name, data in pages:
        path = directory / f"{name}.json"
        path.write_bytes(data)
        files.append(path)
    return config, files


def collect(config, files, parent, *, wall=WALL, mode="normal", **kwargs):
    result = call("intraday_probe", "collect", config, wall, parent, mode, *files, **kwargs)
    return result if kwargs.get("status") else Path(result.stdout.strip())


def example_pages():
    return [("first", page({"SYNTHA": [bar("2024-01-02T00:00:00-05:00"), bar("2024-01-02T14:30:00Z")]}, "A")),
            ("A", page({"SYNTHA": [bar(LAST)], "SYNTHB": [bar(FIRST, c="123.4567891200")]}, "B")),
            ("B", page({"SYNTHE": [], "SYNTHB": [bar(LAST)]}, currency="USD"))]


def inspect_archive(run, config, files, wall=WALL):
    raw_manifest = (run / "manifest.json").read_bytes()
    manifest = json.loads(raw_manifest)
    cfg = json.loads(config.read_bytes())
    version = cfg["schema_version"]
    profile = cfg["request"]
    requested = profile["symbols"]
    assert manifest["configuration"] == cfg
    assert b'"configuration":' + config.read_bytes() + b',' in raw_manifest
    assert manifest["run_id"] == run.name and manifest["schema_version"] == version
    assert manifest["parser"] == f"alpaca-stock-bars/{version}+sparrow_json/1.0.0"
    assert manifest["started_at"] == manifest["retrieved_at"] == wall.replace(" ", "T") + "Z"
    assert manifest["page_count"] == len(files)
    if version == 2:
        assert stamp(profile["end"]) + MINUTE <= stamp(manifest["started_at"])
    expected = {sym: [] for sym in requested}
    hashes = {}
    tokens = set()
    currency = None
    for i, file in enumerate(files, 1):
        name = f"raw/page-{i:06}.json"
        raw = file.read_bytes()
        assert (run / name).read_bytes() == raw
        hashes[name] = digest(raw)
        decoded = json.loads(raw, parse_float=Decimal)
        token = decoded["next_page_token"]
        if i < len(files):
            assert isinstance(token, str) and token and token not in tokens
            tokens.add(token)
        else:
            assert token is None
        currency = decoded.get("currency", currency)
        for sym, bars in decoded["bars"].items():
            for row in bars:
                t = stamp(row["t"])
                assert stamp(profile["start"]) <= t <= stamp(profile["end"])
                label = utc(t)
                if version == 2:
                    assert t.second == t.microsecond == 0
                assert not expected[sym] or label > expected[sym][-1][0]
                expected[sym].append((label, *(Decimal(row[k]) for k in FIELDS)))
    assert manifest["returned_currency"] == currency
    assert manifest["requested_symbols"] == requested
    assert manifest["returned_symbols"] == [sym for sym in sorted(expected) if expected[sym]]
    assert manifest["missing_symbols"] == [sym for sym in sorted(expected) if not expected[sym]]
    assert manifest["per_symbol"] == {
        sym: dict(row_count=len(rows), first_timestamp=rows[0][0] if rows else None,
                  last_timestamp=rows[-1][0] if rows else None) for sym, rows in expected.items()}
    csv_bytes = (run / "bars.csv").read_bytes()
    hashes["bars.csv"] = digest(csv_bytes)
    assert manifest["sha256"] == hashes
    assert sorted(p.relative_to(run).as_posix() for p in run.rglob("*") if p.is_file()) == sorted([*hashes, "manifest.json"])
    wanted = [(sym, t, *values, "alpaca", "sip", "raw")
              for sym in sorted(expected) for t, *values in expected[sym]]
    reader = csv.reader(io.StringIO(csv_bytes.decode("ascii")))
    assert next(reader) == HEADER.strip().split(",")
    observed = [(r[0], r[1], *(Decimal(x) for x in r[2:7]), *r[7:]) for r in reader]
    assert observed == wanted, "label or exact OHLCV differs from provider evidence"
    assert manifest["row_count"] == len(wanted)
    return [("alpaca", sym, "sip", "raw", profile["timeframe"], "USD", profile["asof"], t,
             *(int(x * 100_000_000) for x in values)) for sym, t, *values, _, _, _ in wanted]


def import_run(db, run, **kwargs):
    return call("market-storage", "import", "--db", db, "--dataset", run, **kwargs)


def query(db, symbol, profile, first, last, asof=MAPPING):
    return call("market-storage", "query", "--db", db, "--provider", "alpaca", "--symbol", symbol,
                "--feed", "sip", "--adjustment", "raw", "--timeframe", profile, "--currency", "USD",
                "--asof", asof, "--start", first, "--end", last, "--csv").stdout


class Intraday(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="amf-intraday-", dir="/tmp")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def acquire(self, name, req=None, pages=None, **kwargs):
        config, files = fixtures(self.root / name, request() if req is None else req,
                                 example_pages() if pages is None else pages)
        run = collect(config, files, self.root / f"archive-{name}", **kwargs)
        return run, config, files

    def rejected(self, label, message, pages, calls, req=None, mode="normal", wall=WALL):
        parent = self.root / f"archive-{label}"
        result, _, _ = self.acquire(label, req, pages, status=1, mode=mode, wall=wall)
        self.assertEqual(result.stdout, f"calls={calls}\n")
        self.assertIn(message, result.stderr)
        self.assertFalse(list(parent.glob(".incomplete-*")))
        if mode == "publish":
            (existing,) = list(parent.glob("run-*"))
            self.assertEqual(list(existing.iterdir()), [])
        else:
            self.assertFalse(list(parent.iterdir()) if parent.exists() else [])

    def test_temporal_and_schema(self):
        labels = ["2024-01-02T14:30:00Z", "2024-01-31T23:59:00Z", "2023-12-31T23:59:00Z",
                  "2024-02-28T23:59:00Z", "2024-02-29T23:59:00Z", "2024-03-10T01:59:00-05:00",
                  "2024-03-10T03:00:00-04:00", "2024-11-03T01:30:00-04:00", "2024-11-03T01:30:00-05:00",
                  "2024-06-01T23:59:00.000-05:30", "2024-06-01T00:00:00+05:30"]
        for zone in ("UTC", "America/New_York", "Pacific/Auckland"):
            for label in labels:
                t = stamp(label)
                self.assertEqual(call("intraday_probe", "time", label, timezone=zone).stdout.strip(),
                                 f"{utc(t)} {utc(t + MINUTE)}")
        for label in ("2024-01-02T14:30:01Z", "2024-01-02T14:30:00.001Z", "2023-02-29T14:30:00Z",
                      "2024-04-31T14:30:00Z", "2024-01-02T24:00:00Z", "2024-01-02T14:30:60Z",
                      "2024-01-02T14:30:00", "2399-12-31T23:59:00Z", "1901-01-01T00:00:00+00:01"):
            with self.subTest(label=label):
                call("intraday_probe", "time", label, status=1)
        parsed = call("intraday_probe", "parse", ROOT / "examples/alpaca-minute-request.json").stdout.splitlines()
        self.assertEqual(parsed[0], "2 1Min")
        self.assertEqual(parse_qs(parsed[1]), {k: [v] for k, v in dict(
            symbols="SYNTHA,SYNTHB", timeframe="1Min", start="2024-01-02T14:30:00Z",
            end="2024-01-02T14:35:00Z", feed="sip", adjustment="raw", asof=MAPPING,
            currency="USD", sort="asc", limit="1000").items()})
        config = self.root / "request.json"
        cfg = encoded(request())
        for original, replacement in [(b'"schema_version":2', b'"schema_version":1'),
                                      (b'"schema_version":2', b'"schema_version":3'),
                                      (b'"schema_version":2', b'"schema_version":2,"surplus":0'),
                                      (b'"schema_version":2', b'"schema_version":2,"schema_versio\\u006e":2'),
                                      (b'"1Min"', b'"1Day"'), (b'"1Min"', b'"1min"'), (b'"sip"', b'"iex"'),
                                      (FIRST.encode(), b"2024-01-02T05:00:01Z"),
                                      (LAST.encode(), b"2024-01-02T21:01:01Z"),
                                      (LAST.encode(), b"2024-01-02T04:00:00Z")]:
            with self.subTest(replacement=replacement):
                config.write_bytes(cfg.replace(original, replacement, 1))
                call("intraday_probe", "parse", config, status=1)

    def test_archive_oracle(self):
        run, config, files = self.acquire("positive")
        expected = inspect_archive(run, config, files)
        again = collect(config, files, self.root / "again", timezone="Pacific/Auckland")
        self.assertEqual(inspect_archive(again, config, files), expected)
        for name in ("bars.csv", "manifest.json"):
            self.assertEqual((run / name).read_bytes().replace(run.name.encode(), again.name.encode()),
                             (again / name).read_bytes())
        self.assertEqual(call("intraday_probe", "verify", run).stdout, "1Min 5\n")

    def test_alignment(self):
        self.rejected("seconds", "whole UTC minute", [("first", page({"SYNTHA": [bar("2024-01-02T14:30:25Z")]}))], 1)

    def test_unfinished(self):
        self.rejected("unfinished", "has not ended", example_pages(), 0, wall="2024-01-02 21:01:59.999999999")
        self.rejected("future", "has not ended", [("first", page())], 0, mode="empty", wall="2024-01-02 21:01:00")
        run, config, files = self.acquire("edge", request(first=LAST, last=LAST), [("first", page({"SYNTHA": [bar(LAST)]}))])
        self.assertEqual(len(inspect_archive(run, config, files)), 1)

    def test_order(self):
        self.rejected("reversed", "non-increasing", [("first", page({"SYNTHA": [bar(LAST)]}, "A")),
                                                      ("A", page({"SYNTHA": [bar(FIRST)]}))], 2)

    def test_duplicate(self):
        self.rejected("duplicate", "non-increasing", [("first", page({"SYNTHA": [bar(FIRST),
                      bar("2024-01-02T00:00:00-05:00")]}))], 1)

    def test_bounds_and_failures(self):
        for label, message, pages, calls, bounds in [
            ("token", "repeated continuation", [("first", page(token="A")), ("A", page(token="A"))], 2, {}),
            ("nulltype", "expected a JSON string", [("first", page(token=12))], 1, {}),
            ("emptytoken", "empty continuation", [("first", page(token=""))], 1, {}),
            ("above", "outside request", [("first", page({"SYNTHA": [bar("2024-01-02T21:02:00Z")]}))], 1, {}),
            ("below", "outside request", [("first", page({"SYNTHA": [bar("2024-01-02T04:59:00Z")]}))], 1, {}),
            ("pages", "page limit", example_pages(), 1, {"max_pages": 1}),
            ("rows", "run bar limit", example_pages(), 2, {"max_bars": 2}),
            ("limit", "page bar limit", example_pages(), 1, {"limit": 1}),
            ("bytes", "response byte limit", example_pages(), 1, {"max_response_bytes_per_page": 100}),
            ("empty", "no bars", [("first", page({"SYNTHE": []}))], 1, {}),
        ]:
            with self.subTest(label=label):
                self.rejected(label, message, pages, calls, request(**bounds))
        self.rejected("retry", "attempt limit", [("first", page())] * 2, 2, request(max_attempts_per_page=2), mode="retry")
        self.rejected("elapsed", "run deadline", example_pages(), 1, request(run_timeout_seconds=1), mode="elapsed")
        self.rejected("write", "cannot write normalized", example_pages(), 3, mode="write")
        self.rejected("publish", "cannot publish", example_pages(), 3, mode="publish")
        run, config, files = self.acquire("allowed", pages=[("first", page({"SYNTHE": []}))], mode="empty")
        self.assertEqual(inspect_archive(run, config, files), [])
        self.assertEqual(call("intraday_probe", "verify", run).stdout, "1Min 0\n")
        db = self.root / "empty.sqlite"
        call("market-storage", "init", "--db", db)
        self.assertIn("disposition=no_observations bars=0", import_run(db, run).stdout)
        self.assertIn("datasets=0 bars=0", call("market-storage", "summary", "--db", db).stdout)

    def test_invalid_provider_fields(self):
        for case, row, diagnostic in [
            ("fractional", bar("2024-01-02T14:30:00.1Z"), "nonzero fractional"),
            ("calendar", bar("2024-02-30T14:30:00Z"), "invalid"),
            ("ohlc", bar(FIRST, h="123.01"), "core OHLC"),
            ("volume", bar(FIRST, v="10000000000"), "volume exceeds"),
            ("trades", bar(FIRST, n="-1"), "trade count"),
            ("vwap", bar(FIRST, vw="1.000000001"), "eight decimal places"),
        ]:
            with self.subTest(case=case):
                self.rejected(case, diagnostic, [("first", page({"SYNTHA": [row]}))], 1)
        self.rejected("symbol", "unrequested symbol", [("first", page({"OTHER": [bar(FIRST)]}))], 1)
        self.rejected("currency", "currency is not USD", [("first", page({"SYNTHA": [bar(FIRST)]}, currency="EUR"))], 1)

    def test_price_fields(self):
        # Vary one field only. The other fields leave room on both sides
        # of the test value, including for a one-unit conflict.
        def sample(label, text):
            prices = dict(o="123", h="125", l="121", c="123", vw="122")
            if field == "l":
                prices.update(o="124", c="124")
            prices[field] = text
            return bar(label, **prices)

        def pages(*rows):
            return [("first", page({"SYNTHA": rows}))]

        def snapshot():
            with contextlib.closing(sqlite3.connect(db)) as sql:
                return list(sql.iterdump())

        for profile in ("1Day", "1Min"):
            req = request(profile, symbols=("SYNTHA",))
            for field in ("o", "h", "l", "c", "vw"):
                with self.subTest(profile=profile, field=field):
                    name = f"{profile}-{field}"
                    db = self.root / f"{name}.sqlite"
                    call("market-storage", "init", "--db", db)
                    raw_hashes, manifests, csvs = set(), set(), set()
                    spellings = ("123.45678912", "0.0012345678912e5", "1234567891200E-10")
                    for i, text in enumerate(spellings):
                        run, config, files = self.acquire(f"{name}-{i}", req, pages(sample(LAST, text)))
                        expected = inspect_archive(run, config, files)
                        manifest = (run / "manifest.json").read_bytes()
                        raw_hashes.add(json.loads(manifest)["sha256"]["raw/page-000001.json"])
                        manifests.add(digest(manifest))
                        csvs.add((run / "bars.csv").read_bytes())
                        self.assertEqual(call("intraday_probe", "verify", run).stdout, f"{profile} 1\n")
                        self.assertIn(f"new_bars={int(i == 0)}", import_run(db, run).stdout)

                    self.assertEqual(len(csvs), 1)
                    self.assertEqual(len(raw_hashes), len(spellings))
                    self.assertEqual(len(manifests), len(spellings))
                    with contextlib.closing(sqlite3.connect(db)) as sql:
                        cols = KEY + ("open", "high", "low", "close", "volume")
                        self.assertEqual(sql.execute("SELECT " + ",".join(cols) + " FROM bars").fetchall(), expected)
                        links = sql.execute("SELECT digest FROM datasets JOIN dataset_bars USING(digest) "
                                            "JOIN bars ON bars.id=bar_id").fetchall()
                        self.assertCountEqual(links, [(d,) for d in manifests])

                    self.rejected(name + "-precision", "eight decimal places",
                                  pages(sample(LAST, "0.123456789121e3")), 1, req)
                    if field != "vw":
                        # A new earlier row and its provenance must not survive
                        # the later same-key conflict. VWAP is not stored.
                        conflict = pages(sample(FIRST, spellings[0]), sample(LAST, "0.12345678913e3"))
                        run, _, _ = self.acquire(name + "-conflict", req, conflict)
                        before = snapshot()
                        self.assertIn("conflicting_observation", import_run(db, run, status=3).stderr)
                        self.assertEqual(snapshot(), before)

    def test_storage_oracle(self):
        db = self.root / "history.sqlite"
        call("market-storage", "init", "--db", db)
        daily = request("1Day", first=FIRST, last=FIRST, symbols=("SYNTHA",))
        run, config, files = self.acquire("daily", daily, [("first", page({"SYNTHA": [bar(FIRST, c="124")]}))])
        expected = inspect_archive(run, config, files)
        manifest0 = (run / "manifest.json").read_bytes()
        self.assertIn("new_bars=1", import_run(db, run).stdout)
        with contextlib.closing(sqlite3.connect(db)) as sql:
            schema = sql.execute("SELECT * FROM sqlite_master ORDER BY name").fetchall()
        # Reopen a populated v1 DB. A matching label already exists under a
        # daily key with a different close, so relabeling would also conflict.
        minute, config, files = self.acquire("minute")
        minute_rows = inspect_archive(minute, config, files)
        expected.extend(minute_rows)
        manifest1 = (minute / "manifest.json").read_bytes()
        self.assertIn("new_bars=5", import_run(db, minute).stdout)
        self.assertIn("already_imported", import_run(db, minute).stdout)
        repeated = collect(config, files, self.root / "repeat")
        manifest2 = (repeated / "manifest.json").read_bytes()
        self.assertIn("new_bars=0", import_run(db, repeated).stdout)
        different = request(asof="2024-01-03")
        mapped, config, files = self.acquire("mapping", different)
        expected.extend(inspect_archive(mapped, config, files))
        manifest3 = (mapped / "manifest.json").read_bytes()
        self.assertIn("new_bars=5", import_run(db, mapped).stdout)
        for profile, close in [("1Day", "124.00000000"), ("1Min", "123.45678912")]:
            data = query(db, "SYNTHA", profile, FIRST, FIRST)
            self.assertEqual(len(data.splitlines()), 2)
            self.assertEqual(data.splitlines()[1].split(",")[1:2], [FIRST])
            self.assertEqual(data.splitlines()[1].split(",")[5], close)
        self.assertEqual(query(db, "SYNTHA", "1Min", "2024-01-02T14:30:01Z", "2024-01-02T21:00:59Z"), HEADER)
        self.assertEqual(len(query(db, "SYNTHA", "1Min", FIRST, LAST, "2024-01-03").splitlines()), 4)
        conflicting = [("first", page({"SYNTHA": [bar("2024-01-02T05:01:00Z"), bar("2024-01-02T14:30:00Z", c="124")]}))]
        bad, _, _ = self.acquire("conflict", pages=conflicting)
        import_run(db, bad, status=3)
        with contextlib.closing(sqlite3.connect(db)) as sql:
            self.assertEqual(sql.execute("PRAGMA user_version").fetchone(), (1,))
            self.assertEqual(sql.execute("SELECT * FROM sqlite_master ORDER BY name").fetchall(), schema)
            self.assertEqual(sql.execute("SELECT " + ",".join(KEY + ("open", "high", "low", "close", "volume")) +
                                         " FROM bars ORDER BY " + ",".join(KEY)).fetchall(), sorted(expected))
            for raw, n, version in ((manifest0, 1, 1), (manifest1, 5, 2), (manifest2, 5, 2), (manifest3, 5, 2)):
                info = json.loads(raw)
                sha = digest(raw)
                self.assertEqual(sql.execute("SELECT manifest_schema,manifest,parser,row_count,run_id,started_at,retrieved_at"
                                             " FROM datasets WHERE digest=?", (sha,)).fetchone(),
                                 (version, raw, info["parser"], n, info["run_id"], info["started_at"], info["retrieved_at"]))
                links = sql.execute("SELECT " + ",".join(KEY) + " FROM dataset_bars JOIN bars ON bars.id=bar_id"
                                    " WHERE digest=? ORDER BY " +
                                    ",".join(KEY), (sha,)).fetchall()
                req = info["configuration"]["request"]
                self.assertEqual(links, sorted(r[:8] for r in expected if r[4] == req["timeframe"] and r[6] == req["asof"]))
            self.assertEqual(sql.execute("SELECT count(*) FROM datasets").fetchone(), (4,))
            self.assertEqual(sql.execute("SELECT count(*) FROM dataset_bars").fetchone(), (16,))

    def test_manifest_profile(self):
        run, _, _ = self.acquire("manifest")
        path = run / "manifest.json"
        original = json.loads(path.read_bytes())
        for key, value, reason in [
            ("schema_version", 1, "invalid_manifest_identity"),
            ("parser", "alpaca-stock-bars/1+sparrow_json/1.0.0", "invalid_manifest_identity"),
            ("started_at", LAST, "invalid_dataset_content"),
            ("retrieved_at", LAST, "invalid_retrieval_time"),
            ("row_count", 4, "invalid_row_count"),
        ]:
            with self.subTest(key=key):
                path.write_bytes(encoded(original | {key: value}))
                self.assertIn(reason, call("intraday_probe", "verify", run, status=1).stderr)
        changed = copy.deepcopy(original)
        changed["configuration"]["schema_version"] = 1
        changed["configuration"]["request"]["timeframe"] = "1Day"
        path.write_bytes(encoded(changed))
        self.assertIn("invalid_manifest_identity", call("intraday_probe", "verify", run, status=1).stderr)
        path.write_bytes(encoded(original).replace(b'"schema_version":2',
                         b'"schema_version":2,"schema_versio\\u006e":2', 1))
        self.assertIn("invalid_dataset_content", call("intraday_probe", "verify", run, status=1).stderr)

    def test_raw_csv_disagreement(self):
        run, _, _ = self.acquire("tampered")
        path = run / "manifest.json"
        doc = json.loads(path.read_bytes())
        for relative, old, new in [("bars.csv", b",123.45678912,", b",123.45678913,"),
                                   ("raw/page-000001.json", b'"c":123.45678912', b'"c":123.45678913')]:
            with self.subTest(relative=relative):
                item = run / relative
                old_item = item.read_bytes()
                changed = old_item.replace(old, new, 1)
                self.assertNotEqual(old_item, changed)
                item.write_bytes(changed)
                self.assertIn("sha256_mismatch", call("intraday_probe", "verify", run, status=1).stderr)
                modified = copy.deepcopy(doc)
                modified["sha256"][relative] = digest(changed)
                path.write_bytes(encoded(modified))
                self.assertIn("raw_csv_mismatch", call("intraday_probe", "verify", run, status=1).stderr)
                item.write_bytes(old_item)
                path.write_bytes(encoded(doc))


if __name__ == "__main__":
    unittest.main()
