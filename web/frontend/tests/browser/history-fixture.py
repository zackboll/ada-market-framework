# SPDX-License-Identifier: Apache-2.0
"""Build an invented browser fixture and read its exact values independently."""
from contextlib import closing
from datetime import date, timedelta
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "services/market_history/tests"))
from test_history import BASE, MAX, WIDE_KEY, WIDE_TIMES, add, oracle, writable
import test_minute_analysis
import test_minute_history


def populate(db):
    with writable(db) as conn:
        conn.execute("BEGIN IMMEDIATE")
        for i in range(120):
            day = date(2024, 1, 2) + timedelta(days=i)
            if i % 7 == 1:
                continue
            price = 10_000_000_000 + 18_000_000 * i + 90_000_000 * (i % 6)
            opened, closed = (price, price + 210_000_000) if i % 2 else (price + 140_000_000, price)
            add(conn, BASE, day.isoformat() + "T05:00:00Z", opened, max(opened, closed) + 90_000_000,
                price - 80_000_000, closed, (750_000 + (i % 12) * 60_000) * 100_000_000 + 1)
        edge = "2024-05-01T23:59:59Z"
        add(conn, BASE, edge, 11_917_000_001, 12_165_000_007, 11_800_000_003, 12_090_000_009, MAX)
        for key in (BASE | {"feed": "iex"}, BASE | {"asof": "2023-12-31"}, BASE | {"timeframe": "1Min"},
                    BASE | {"currency": "CAD"}, BASE | {"adjustment": "split"}):
            add(conn, key, edge, MAX - 2, MAX, MAX - 3, MAX - 1, MAX)
        for i in range(108):
            add(conn, BASE | {"asof": (date(2025, 1, 1) + timedelta(days=i)).isoformat()}, edge, 3, 4, 1, 2, 1)
            add(conn, BASE | {"symbol": f"TEST{i:03}"}, edge, 2, 4, 1, 3, 0)
        for i in range(16385):
            day = date(1970, 1, 1) + timedelta(days=i)
            add(conn, BASE | {"symbol": "TEST001"}, day.isoformat() + "T05:00:00Z", 2, 4, 1, 3, 0)
        for stamp in WIDE_TIMES:
            add(conn, WIDE_KEY, stamp, MAX, MAX, MAX, MAX, MAX)
        for stamp in ("2024-01-01T00:00:00Z", "2024-01-01T23:59:59Z"):
            add(conn, BASE | {"symbol": "DAYCLASH"}, stamp, 2, 4, 1, 3, 0)
        for i in range(1001):
            add(conn, BASE | {"symbol": "DAYCLASH", "adjustment": "split"},
                f"2024-01-01T00:{i // 60:02d}:{i % 60:02d}Z", 2, 4, 1, 3, 0)
        for stamp in ("0001-01-01T00:00:00Z", "1901-01-01T00:00:00Z"):
            add(conn, BASE | {"symbol": "DATEEDGE"}, stamp, 2, 4, 1, 3, 0)
        conn.execute("COMMIT")


if __name__ == "__main__":
    action, file, *args = sys.argv[1:]
    db = Path(file)
    if action in ("seed", "empty", "minute", "minute-studies"):
        subprocess.run([ROOT / "build/bin/market-storage", "init", "--db", db], check=True, stdout=subprocess.DEVNULL)
        if action == "seed":
            populate(db)
        elif action.startswith("minute"):
            test_minute_history.populate(db)
            if action == "minute-studies":
                test_minute_analysis.populate_browser(db)
    elif action == "oracle":
        query = json.loads(args[0])
        print(json.dumps(oracle(db, query["series"], query["start"], query["end"])))
    elif action == "check":
        query = json.loads(args[0])
        rows = test_minute_analysis.stored(db, query["series"], query["from"] or "0001-01-01T00:00:00Z", query["end"])
        test_minute_analysis.compare(rows, query["start"], query["configs"], json.load(sys.stdin), None)
    elif action == "indicators":
        sys.path.insert(0, str(ROOT / 'indicators/tests'))
        from test_reference import D, SCALE, reference
        bars = oracle(db, BASE, '2024-01-01T00:00:00Z', '2024-05-01T23:59:59Z')
        ticks = [(b['timestamp'], *(int(D(b[k]) * SCALE) for k in ('high', 'low', 'close'))) for b in bars]
        # Order the independent oracle fields as in the default inspector.
        order = (0, 1, 6, 7, 8, 9, 2, 3, 4, 5, 10)
        print(json.dumps([[None if row[i] is None else float(row[i]) for i in order]
                          for row in reference(ticks, (20, 50, 14, 12, 26, 9, 20, 14), D(2))]))
    elif action == "busy":
        with writable(db) as conn:
            conn.execute("BEGIN EXCLUSIVE")
            print("locked", flush=True)
            sys.stdin.readline()
            conn.execute("ROLLBACK")
    else:
        raise SystemExit("unknown fixture operation")