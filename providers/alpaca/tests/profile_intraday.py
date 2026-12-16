# SPDX-License-Identifier: Apache-2.0
"""Profile bounded synthetic archives through the production Ada path."""

import argparse
import contextlib
import datetime as dt
import platform
import resource
import sqlite3
import tempfile
import time
from pathlib import Path

from test_intraday import (MINUTE, UTC, bar, call, collect, digest, fixtures, import_run,
                           inspect_archive, page, query, request, utc)

SESSION = 390
PAGE = 1_000
ASOF = "2024-12-31"
SYMBOLS = tuple(f"SYNTH{c}" for c in "ABCDE")


def measured(fn, *args, **kwargs):
    start = time.perf_counter()
    value = fn(*args, **kwargs)
    return time.perf_counter() - start, value


def workload(root, sessions, symbols, archives):
    db = root / "history.sqlite"
    call("market-storage", "init", "--db", db)
    decode = collection = verify = imported = duplicate = 0.0
    count = 0
    for batch in range(archives):
        first = dt.datetime(2020, 1, 1, 14, 30, tzinfo=UTC) + dt.timedelta(days=batch * sessions)
        labels = [utc(first + dt.timedelta(days=day) + n * MINUTE)
                  for day in range(sessions) for n in range(SESSION)]
        records = [(sym, bar(t, v=str(10 + (i + s + batch) % 131)))
                   for s, sym in enumerate(symbols) for i, t in enumerate(labels)]
        pages = []
        for offset in range(0, len(records), PAGE):
            groups = {}
            for sym, row in records[offset:offset + PAGE]:
                groups.setdefault(sym, []).append(row)
            i = offset // PAGE
            pages.append((f"P{i}" if i else "first",
                          page(groups, f"P{i + 1}" if offset + PAGE < len(records) else None)))
        cap = request(first=labels[0], last=labels[-1], symbols=symbols, asof=ASOF, limit=PAGE)
        config, files = fixtures(root / f"input-{batch}", cap, pages)
        parsed_rows, decode_seconds = call("intraday_probe", "decode", config, "unused", root, "normal", *files).stdout.split()
        assert int(parsed_rows) == len(records)
        decode += float(decode_seconds)
        dt_collect, run = measured(collect, config, files, root / "runs")
        collection += dt_collect
        dt_verify, result = measured(call, "intraday_probe", "verify", run)
        verify += dt_verify
        assert result.stdout == f"1Min {len(records)}\n"
        dt_import, result = measured(import_run, db, run)
        imported += dt_import
        assert f"new_bars={len(records)}" in result.stdout
        dt_repeat, result = measured(import_run, db, run)
        duplicate += dt_repeat
        assert "already_imported" in result.stdout
        count += len(records)

        # Verify the full normalized data independently on the outer batches;
        # a repeat collection must reproduce all bytes except the new run ID.
        if batch in {0, archives - 1}:
            assert len(inspect_archive(run, config, files)) == len(records)
            again = collect(config, files, root / "repeat")
            assert (run / "bars.csv").read_bytes() == (again / "bars.csv").read_bytes()
            manifest = (run / "manifest.json").read_bytes()
            other = (again / "manifest.json").read_bytes()
            assert manifest.replace(run.name.encode(), again.name.encode()) == other
            assert digest(manifest) != digest(other)
            with contextlib.closing(sqlite3.connect(db)) as sql:
                assert sql.execute("SELECT manifest FROM datasets WHERE digest=?", (digest(manifest),)).fetchone() == (manifest,)

    # Last session inclusive, one symbol, using the real CLI and an
    # independent SQLite plan/key/count check. Includes process/CSV overhead.
    start, end = labels[-SESSION], labels[-1]
    elapsed, result = measured(query, db, symbols[0], "1Min", start, end, ASOF)
    assert len(result.splitlines()) == SESSION + 1
    with contextlib.closing(sqlite3.connect(db)) as sql:
        assert sql.execute("SELECT count(*) FROM bars WHERE timeframe='1Min'").fetchone() == (count,)
        assert sql.execute("SELECT count(*) FROM dataset_bars").fetchone() == (count,)
        assert sql.execute("SELECT count(*) FROM datasets").fetchone() == (archives,)
        predicate = ("FROM bars WHERE provider='alpaca' AND symbol=? AND feed='sip' AND adjustment='raw' "
                     "AND timeframe='1Min' AND currency='USD' AND asof=? AND timestamp BETWEEN ? AND ?")
        parameters = (symbols[0], ASOF, start, end)
        plan = sql.execute("EXPLAIN QUERY PLAN SELECT timestamp " + predicate + " ORDER BY timestamp", parameters).fetchall()
        assert "SEARCH bars USING" in str(plan) and "timestamp>? AND timestamp<?" in str(plan), plan
        assert sql.execute("SELECT count(*) " + predicate, parameters).fetchone() == (SESSION,)
    print(f"{count:,} rows / {archives} archives: decode {count / decode:,.0f} rows/s; "
          f"collect {count / collection:,.0f}; verify {count / verify:,.0f}; import {count / imported:,.0f}; "
          f"duplicate {count / duplicate:,.0f} rows/s ({duplicate / archives * 1000:.1f} ms/archive); "
          f"390-row query {elapsed * 1000:.2f} ms; DB {db.stat().st_size:,} B; "
          f"child peak {resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss:,} KiB", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--small", action="store_true", help="skip the two cumulative storage workloads")
    args = parser.parse_args()
    print(f"{platform.platform()}; Python {platform.python_version()}; SQLite {sqlite3.sqlite_version}", flush=True)
    # Run each workload in a fresh process so RUSAGE_CHILDREN is per workload.
    import multiprocessing

    cases = [(1, SYMBOLS[:1], 1), (5, SYMBOLS[:1], 1), (5, SYMBOLS, 1)]
    if not args.small:
        cases += [(5, SYMBOLS, 11), (5, SYMBOLS, 103)]
    with tempfile.TemporaryDirectory(prefix="amf-intraday-profile-", dir="/tmp") as tmp:
        for n, case in enumerate(cases):
            root = Path(tmp) / str(n)
            root.mkdir(mode=0o700)
            worker = multiprocessing.get_context("fork").Process(target=workload, args=(root, *case))
            worker.start()
            worker.join()
            if worker.exitcode != 0:
                raise SystemExit(worker.exitcode or 1)
