#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Write the invented datasets of the research tutorials (MARKET-DOC-034).

usage: generate.py [--check]

Writes tutorial_daily.csv and tutorial_minute.csv beside this script. With
``--check`` it writes nothing and fails if a file differs. The prices follow
a fixed arithmetic pattern and describe no real instrument. Two bars are
left out on purpose, so that the tutorials can show what a missing
observation does.
"""
from __future__ import annotations

import datetime
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
HEADER = "symbol,timestamp,open,high,low,close,volume,source,feed,adjustment"
SEED_DAILY = 7
SEED_MINUTE = 7


def noise(seed: int, bound: int):
    """Whole numbers from -bound to bound from a linear congruential generator."""
    while True:
        seed = (seed * 1_103_515_245 + 12_345) % 2**31
        yield (seed >> 16) % (2 * bound + 1) - bound


def row(symbol: str, stamp: str, opening: int, closing: int, volume: int) -> str:
    cents = (opening, max(opening, closing) + 10, min(opening, closing) - 10, closing)
    prices = ",".join(f"{value // 100}.{value % 100:02d}" for value in cents)
    return f"{symbol},{stamp},{prices},{volume},synthetic,synthetic,raw"


def daily(seed: int = SEED_DAILY) -> list[str]:
    """90 weekdays. DEMOA has short trends in noise, DEMOB drifts; DEMOB has no bar on 2024-01-10."""
    rows = []
    close = {"DEMOA": 4_000, "DEMOB": 2_500}
    steps = {"DEMOA": noise(seed, 60), "DEMOB": noise(11, 15)}
    day, index = datetime.date(2024, 1, 1), 0
    while index < 90:
        if day.weekday() < 5:
            for symbol in close:
                step = next(steps[symbol])
                slope = (24 if index % 23 < 13 else -26) if symbol == "DEMOA" else 3
                opening = close[symbol] + step // 4
                closing = close[symbol] + slope + step
                close[symbol] = closing
                if (symbol, str(day)) != ("DEMOB", "2024-01-10"):
                    rows.append(row(symbol, f"{day}T00:00:00Z", opening, closing, 1_000 + 10 * index))
            index += 1
        day += datetime.timedelta(days=1)
    return rows


def minute(seed: int = SEED_MINUTE) -> list[str]:
    """12 sessions of 30 minutes from 14:30 UTC. 14:47 on 2024-03-05 is missing."""
    rows = []
    close, steps = 5_000, noise(seed, 9)
    monday = datetime.date(2024, 3, 4)
    days = [monday + datetime.timedelta(days=7 * (n // 5) + n % 5) for n in range(12)]
    for number, day in enumerate(days):
        for index in range(30):
            step = next(steps)
            slope = 4 if (index + 7 * number) % 19 < 11 else -5
            opening, closing = close + step // 3, close + slope + step
            close = closing
            if (str(day), index) != ("2024-03-05", 17):
                rows.append(row("DEMOM", f"{day}T14:{30 + index}:00Z", opening, closing, 100 + index))
    return rows


def main() -> int:
    failed = False
    for name, rows in (("tutorial_daily.csv", daily()), ("tutorial_minute.csv", minute())):
        content, path = "\n".join([HEADER, *rows]) + "\n", HERE / name
        if sys.argv[1:] != ["--check"]:
            path.write_text(content, encoding="ascii")
        elif not path.is_file() or path.read_text(encoding="ascii") != content:
            print(f"{path} differs from the output of generate.py", file=sys.stderr)
            failed = True
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
