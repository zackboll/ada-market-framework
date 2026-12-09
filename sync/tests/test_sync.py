# SPDX-License-Identifier: Apache-2.0
"""Offline CLI, archive, and independent SQLite checks for STORAGE-002."""

import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
from tempfile import TemporaryDirectory


BIN = Path("build/bin")
CONFIG = json.loads(Path("examples/sync-config.json").read_text())
SESSIONS = json.loads(Path("examples/sync-sessions.json").read_text())
KEY = "synthetic-no-network-key"
SECRET = "SYNTHETICSECRET"
ENV = {k: v for k, v in os.environ.items() if k not in (
    "APCA_API_KEY_ID", "APCA_API_SECRET_KEY", "SSLKEYLOGFILE")}


def run(command, *args, code=0, credentials=None):
    env = ENV | (credentials or {})
    p = subprocess.run([str(BIN / command), *map(str, args)], env=env,
                       text=True, capture_output=True, timeout=30)
    assert p.returncode == code, (command, p.returncode, p.stdout, p.stderr)
    return p.stdout, p.stderr


def write(path, data):
    path.write_text(json.dumps(data), encoding="utf-8")


with TemporaryDirectory(prefix="market-sync-test-") as tmp:
    root = Path(tmp)
    report, _ = run("test_sync", root)
    print(report, end="")

    def query(db, sql):
        with sqlite3.connect(f"{db.as_uri()}?mode=ro", uri=True) as con:
            return con.execute(sql).fetchall()

    stamps = [s["label_utc"] for s in SESSIONS["sessions"]]
    winter = "2024-01-02T05:00:00Z"
    mon, tue, wed, fri = stamps
    for name, expected in {
        "backfill": [winter, *stamps],
        "partial": [winter, mon, tue, wed, "2024-07-04T04:00:00Z", fri],
        "empty": stamps,
        "conflict": [wed, fri],
        "bounds": [wed],
        "short-response": stamps,
    }.items():
        db = root / f"{name}.db"
        assert query(db, "select timestamp from bars order by timestamp") == [(s,) for s in expected]
        assert query(db, "select distinct provider, symbol, feed, adjustment, timeframe, currency, asof from bars") == [
            ("alpaca", "SYNTHA", "sip", "raw", "1Day", "USD", "2024-07-05")]
    assert query(root / "backfill.db", "select distinct close, volume from bars") == [(1800000000, 4200000000)]
    assert query(root / "conflict.db", "select close from bars order by timestamp") == [(1800000000,), (100000000,)]
    assert len(query(root / "identity.db", "select distinct provider, feed, adjustment, timeframe, currency, asof from bars")) == 6

    archives = list(root.glob("archives-*/run-*"))
    assert len(archives) == 13
    for archive in archives:
        manifest = json.loads((archive / "manifest.json").read_text())
        for filename, digest in manifest["sha256"].items():
            assert hashlib.sha256((archive / filename).read_bytes()).hexdigest() == digest
        assert manifest["configuration"]["request"]["asof"] == "2024-07-05"
    empty = next(a for a in archives if json.loads((a / "manifest.json").read_text())["row_count"] == 0)
    empty_manifest = json.loads((empty / "manifest.json").read_text())
    assert empty_manifest["missing_symbols"] == ["SYNTHZ"] and not empty_manifest["returned_symbols"]

    conf, calendar = root / "private-config.json", root / "private-calendar.json"
    config = CONFIG | {"archive_directory": str(root / "private-never-create"), "session_calendar": calendar.name}
    write(conf, config)
    write(calendar, SESSIONS)
    full = root / "backfill.db"
    missing = root / "not-created.db"
    vacant = root / "vacant.db"
    run("market-storage", "init", "--db", vacant)
    assert "no_observations" in run("market-storage", "import", "--db", vacant, "--dataset", empty)[0]
    assert query(vacant, "select count(*) from datasets") == [(0,)]
    snapshot = {p: (p.read_bytes(), p.stat().st_mtime_ns) for p in (full, vacant)}

    def cli(action, db=vacant, *flags, code=0, credentials=None):
        out, err = run("market-sync", action, "--db", db, "--config", conf, *flags,
                       code=code, credentials=credentials)
        for text in (str(root), "private-config", "private-calendar", KEY, SECRET, '"bars"', "1800000000"):
            assert text not in out + err
        return out, err

    assert "--details" in run("market-sync", "--help")[0]
    run("market-sync", "sync", "--details", code=2)
    assert cli("plan", missing, code=1)[1] == "failure=storage_failure\n"
    assert not missing.exists()
    assert cli("sync", missing, code=1)[1] == "failure=storage_failure\n"
    assert not missing.exists()
    assert cli("plan")[0].splitlines() == ["expected=4", "existing=0", "missing=4", "deferred=0", "windows=1"]
    details = cli("plan", vacant, "--details")[0]
    assert "calendar=synthetic-july-week-v1 timezone=America/New_York" in details
    assert f"asof=2024-07-05 start={mon} end={fri} sessions=4" in details
    assert "symbol=SYNTHA" in details and "SYNTHA" not in cli("plan")[0]
    assert "disposition=no_work" in cli("sync", full, code=3)[0]
    assert "http_attempts=0" in cli("sync", full, code=3)[0]
    assert cli("sync", code=1)[1] == "failure=environment_rejected\n"
    fake = {"APCA_API_KEY_ID": KEY, "APCA_API_SECRET_KEY": SECRET}
    assert cli("sync", code=1, credentials=fake | {"SSLKEYLOGFILE": str(root / "not-written.keys")})[1] == (
        "failure=environment_rejected\n")
    write(conf, config | {"symbols": [SECRET]})
    assert cli("sync", code=1, credentials=fake)[1] == "failure=environment_rejected\n"
    write(conf, config | {"archive_directory": str(root / SECRET)})
    assert cli("sync", code=1, credentials=fake)[1] == "failure=environment_rejected\n"
    assert not (root / SECRET).exists() and not (root / "not-written.keys").exists()

    for change in (
        {"schema_version": 2}, {"symbols": ["SYNTHA", "SYNTHA"]}, {"symbols": []}, {"symbols": ["a"]},
        {"credentials": SECRET}, {"from_date": "2024-07-06"}, {"through_date": "2024-07-06"},
        {"archive_directory": "/tmp/bad\x00path"}, {"archive_directory": "relative"},
        {"series": CONFIG["series"] | {"feed": "iex"}}, {"series": CONFIG["series"] | {"asof": "2024-02-30"}},
        *({"bounds": CONFIG["bounds"] | {field: value}} for field, value in (
            ("max_calendar_sessions", 3), ("max_symbols", 0), ("max_windows", 1001),
            ("max_http_attempts", 10_001), ("sync_timeout_seconds", 3601), ("max_pages", 21),
            ("max_bars", 19), ("max_attempts_per_page", 4), ("request_timeout_seconds", 11),
            ("max_response_bytes_per_page", 1048577), ("min_request_interval_milliseconds", 120001))),
    ):
        write(conf, config | change)
        assert cli("plan", code=1)[1] == "failure=invalid_configuration\n"
    conf.write_text(json.dumps(config)[:-1] + ',"schema_version":1}')
    assert cli("plan", code=1)[1] == "failure=invalid_configuration\n"
    conf.write_text(" " * 16385)
    assert cli("plan", code=1)[1] == "failure=invalid_configuration\n"

    write(conf, config)
    records = SESSIONS["sessions"]
    for replacement in (
        {"schema_version": 0}, {"calendar_id": ""}, {"timezone": "UTC\n"},
        {"sessions": records[::-1]}, {"sessions": [records[0], *records]},
        {"sessions": [records[0] | {"date": "2024-02-30"}, *records[1:]]},
        {"sessions": [records[0] | {"label_utc": "2024-07-01T00:00:00-04:00"}, *records[1:]]},
        {"sessions": [records[0] | {"label_utc": mon.replace("04:00", "04:61")}, *records[1:]]},
        {"sessions": [records[0] | {"label_utc": tue}, *records[1:]]},
        {"sessions": [records[0] | {"eligible_utc": mon}, *records[1:]]},
        {"sessions": [records[0] | {"eligible_utc": "2024-07-03T00:00:00Z"}, *records[1:]]},
    ):
        write(calendar, SESSIONS | replacement)
        assert cli("plan", code=1)[1] == "failure=invalid_configuration\n"
    calendar.write_text(" " * 524289)
    assert cli("plan", code=1)[1] == "failure=invalid_configuration\n"
    write(calendar, SESSIONS | {"sessions": []})
    assert cli("plan")[0].splitlines() == ["expected=0", "existing=0", "missing=0", "deferred=0", "windows=0"]
    assert "disposition=no_work" in cli("sync", code=3)[0]

    assert not Path(config["archive_directory"]).exists()
    assert not list(root.glob("*.db-*"))
    assert snapshot == {p: (p.read_bytes(), p.stat().st_mtime_ns) for p in snapshot}

print("SQLite oracle, market-sync CLI, bounds, and non-disclosure checks passed (synthetic only)")