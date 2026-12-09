#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Read-only, offline verification of the fixed ALPACA-002 dataset."""

from datetime import datetime, timezone
from decimal import Decimal
import hashlib
import json
from pathlib import Path
import re
import stat
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[3]
SYMBOLS = ["AAPL", "MSFT", "SPY"]
TIMES = [f"2024-01-{day:02d}T05:00:00Z" for day in range(2, 6)]
KEYS = [(symbol, stamp) for symbol in SYMBOLS for stamp in TIMES]
HEADER = "symbol,timestamp,open,high,low,close,volume,source,feed,adjustment"
MAX_PRICE = Decimal("9999999999.99999999")
RFC3339 = re.compile(
    r"[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt][0-9]{2}:[0-9]{2}:[0-9]{2}"
    r"(?:\.0+)?(?:[Zz]|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])"
)


class VerificationError(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise VerificationError(reason)


def read_file(path, cap):
    require(stat.S_ISREG(path.lstat().st_mode), "invalid_run_layout")
    with path.open("rb") as file:
        data = file.read(cap + 1)
    require(0 < len(data) <= cap, "invalid_file_size")
    return data


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate_json_key")
        result[key] = value
    return result


def invalid_number(_):
    raise VerificationError("invalid_json_number")


def decode(data, parse_float=invalid_number):
    return json.loads(data.decode("utf-8"), object_pairs_hook=unique_object,
                      parse_float=parse_float, parse_constant=invalid_number)


def timestamp(text):
    require(isinstance(text, str) and RFC3339.fullmatch(text), "invalid_timestamp")
    # Reject nonzero fractions before datetime can truncate to microseconds.
    iso = text.upper().replace("Z", "+00:00")
    return datetime.fromisoformat(iso).astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def raw_bars(pages, page_limit):
    rows, last, tokens = {}, {}, set()
    currency = None
    for index, page in enumerate(pages, 1):
        token = page["next_page_token"]
        if index == len(pages):
            require(token is None, "invalid_pagination")
        else:
            require(isinstance(token, str) and token and token not in tokens, "invalid_pagination")
            tokens.add(token)
        if "currency" in page:
            require(page["currency"] == "USD", "invalid_currency")
            currency = "USD"
        count = 0
        for symbol, group in page["bars"].items():
            require(symbol in SYMBOLS and isinstance(group, list), "invalid_raw_symbols_or_bars")
            for bar in group:
                count += 1
                stamp = timestamp(bar["t"])
                require(stamp in TIMES, "unexpected_session_timestamp")
                require(stamp > last.get(symbol, ""), "duplicate_or_unordered_raw_bar")
                last[symbol] = stamp
                prices = tuple(bar[key] for key in ("o", "h", "l", "c"))
                require(all(type(p) in (int, Decimal) and 0 < p <= MAX_PRICE for p in prices),
                        "invalid_raw_ohlc")
                opening, high, low, close = prices
                require(low <= min(opening, close) <= max(opening, close) <= high, "invalid_raw_ohlc")
                volume, trades, vwap = bar["v"], bar["n"], bar["vw"]
                require(type(volume) is int and 0 <= volume <= 9_999_999_999, "invalid_raw_volume")
                require(type(trades) is int and 0 <= trades < 2**63, "invalid_raw_trade_count")
                require(type(vwap) in (int, Decimal) and 0 < vwap <= MAX_PRICE, "invalid_raw_vwap")
                # VWAP and trades are raw-only fields in the v1 parser and CSV.
                require(vwap == Decimal(vwap).quantize(Decimal("0.00000001")), "unsupported_vwap_precision")
                rows[symbol, stamp] = (*prices, volume)
        require(count <= page_limit, "page_bar_limit_exceeded")
    require(rows.keys() == set(KEYS), "missing_raw_bars")
    return rows, currency


def check_csv(data, raw):
    header, *lines = data.decode("ascii").splitlines()
    require(header == HEADER and len(lines) == len(KEYS), "invalid_csv_header_or_count")
    for line, key in zip(lines, KEYS):
        symbol, stamp, opening, high, low, close, volume, source, feed, adjustment = line.split(",")
        require((symbol, stamp) == key, "wrong_csv_bar_or_order")
        require((source, feed, adjustment) == ("alpaca", "sip", "raw"), "invalid_csv_provenance")
        values = tuple(map(Decimal, (opening, high, low, close, volume)))
        require(values == raw[key], "raw_csv_mismatch")


def inspect(path):
    expected = (f"bars={len(KEYS)}\nsymbols={len(SYMBOLS)}\nfirst_timestamp={TIMES[0]}\n"
                f"last_timestamp={TIMES[-1]}\nsource=alpaca\nfeed=sip\nadjustment=raw\n")
    # A failure from the inspector may mention the data. Never forward its output.
    result = subprocess.run([ROOT / "build/bin/market", "inspect", path], check=False, timeout=10,
                            env={}, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    require(result.returncode == 0 and result.stdout == expected.encode("ascii"), "market_inspect_failed")


def verify(run):
    run = run.resolve(strict=True)
    mode = run.stat().st_mode
    require(run.name.startswith("run-") and stat.S_ISDIR(mode), "invalid_run_layout")
    require(mode & 0o077 == 0, "run_not_private")
    for parent in (run, *run.parents):
        marker = parent / ".git"
        require(parent.name != ".git" and not (marker.exists() or marker.is_symlink()), "run_inside_git")
    raw_dir = run / "raw"
    require({p.name for p in run.iterdir()} == {"manifest.json", "bars.csv", "raw"}
            and stat.S_ISDIR(raw_dir.lstat().st_mode), "invalid_run_layout")
    manifest = decode(read_file(run / "manifest.json", 32 * 1024))
    request = decode(read_file(ROOT / "examples/alpaca-request.json", 16 * 1024))
    # Compare objects irrespective of JSON formatting, but distinguish true from 1.
    require(json.dumps(manifest["configuration"], sort_keys=True) == json.dumps(request, sort_keys=True),
            "request_provenance_mismatch")
    require(type(manifest["schema_version"]) is int and manifest["schema_version"] == 1
            and manifest["parser"] == "alpaca-stock-bars/1+sparrow_json/1.0.0"
            and isinstance(manifest["build"], str) and manifest["build"]
            and manifest["run_id"] == run.name, "invalid_manifest_identity")
    started, retrieved = manifest["started_at"], manifest["retrieved_at"]
    require(timestamp(started) == started and timestamp(retrieved) == retrieved and started <= retrieved,
            "invalid_retrieval_times")
    per_symbol = {s: {"row_count": len(TIMES), "first_timestamp": TIMES[0], "last_timestamp": TIMES[-1]}
                  for s in SYMBOLS}
    require(manifest["requested_symbols"] == SYMBOLS and manifest["returned_symbols"] == SYMBOLS
            and manifest["missing_symbols"] == [] and manifest["row_count"] == len(KEYS)
            and manifest["per_symbol"] == per_symbol, "invalid_manifest_bar_summary")

    bounds = request["bounds"]
    count = manifest["page_count"]
    require(type(count) is int and 1 <= count <= bounds["max_pages"], "invalid_page_count")
    names = [f"page-{n:06d}.json" for n in range(1, count + 1)]
    require({p.name for p in raw_dir.iterdir()} == set(names), "invalid_raw_page_inventory")
    hashes = manifest["sha256"]
    require(isinstance(hashes, dict) and hashes.keys() == {"bars.csv", *(f"raw/{n}" for n in names)},
            "invalid_hash_inventory")

    def checked_bytes(name, cap):
        data = read_file(run / name, cap)
        require(hashlib.sha256(data).hexdigest() == hashes[name], "sha256_mismatch")
        return data

    pages = [decode(checked_bytes(f"raw/{name}", bounds["max_response_bytes_per_page"]), Decimal)
             for name in names]
    raw, currency = raw_bars(pages, request["request"]["limit"])
    require(manifest["returned_currency"] == currency, "manifest_currency_mismatch")
    check_csv(checked_bytes("bars.csv", 16 * 1024), raw)
    inspect(run / "bars.csv")
    return count


def main():
    if sys.argv[1:] == ["--help"]:
        print("Usage: python3 verify_qualification.py RUN_DIRECTORY")
        return 0
    if len(sys.argv) != 2:
        print("qualification=FAIL check=expected_one_run_directory", file=sys.stderr)
        return 2
    try:
        pages = verify(Path(sys.argv[1]))
    except VerificationError as error:
        print(f"qualification=FAIL check={error}", file=sys.stderr)
        return 1
    except (OSError, ValueError, KeyError, TypeError, AttributeError, ArithmeticError, RuntimeError,
            subprocess.SubprocessError):
        # Exception text can contain licensed values, tokens, or local paths.
        print("qualification=FAIL check=unreadable_or_malformed_run_or_inspector", file=sys.stderr)
        return 1
    print(f"qualification=PASS symbols={len(SYMBOLS)} bars={len(KEYS)} pages={pages} "
          "AAPL=4 MSFT=4 SPY=4 sha256=OK raw_csv=OK market_inspect=OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())