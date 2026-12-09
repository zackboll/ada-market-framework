# SPDX-License-Identifier: Apache-2.0
"""Acceptance and corruption cases for the verifier; input is invented."""

import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


source = Path(sys.argv[1])
page = "raw/page-000001.json"
private_marker = "DO_NOT_PRINT_INVENTED_INPUT"


def verify(run, expected, status):
    result = subprocess.run(
        [sys.executable, "providers/alpaca/tools/verify_qualification.py", run],
        capture_output=True, text=True,
    )
    assert result.returncode == status, expected
    assert (result.stdout, result.stderr) == ((expected, "") if status == 0 else ("", expected)), expected


verify(source, "qualification=PASS symbols=3 bars=12 pages=2 AAPL=4 MSFT=4 SPY=4 "
       "sha256=OK raw_csv=OK market_inspect=OK\n", 0)


def reject(reason, filename=None, before=None, after=None, rehash=True, change_manifest=None):
    with tempfile.TemporaryDirectory(dir=source.parent) as tmp:
        run = Path(tmp) / "run-test"
        shutil.copytree(source, run)
        manifest = json.loads((run / "manifest.json").read_bytes())
        manifest["run_id"] = run.name
        if filename is not None:
            original = (run / filename).read_bytes()
            assert before in original
            data = original.replace(before, after, 1)
            (run / filename).write_bytes(data)
            if rehash:
                manifest["sha256"][filename] = hashlib.sha256(data).hexdigest()
        if change_manifest is not None:
            change_manifest(manifest)
        (run / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
        verify(run, f"qualification=FAIL check={reason}\n", 1)


reject("request_provenance_mismatch", change_manifest=lambda m: m["configuration"]["request"].update(feed="iex"))
reject("invalid_manifest_bar_summary", change_manifest=lambda m: m.update(missing_symbols=["SPY"]))
reject("invalid_raw_page_inventory", change_manifest=lambda m: m.update(page_count=1))
reject("invalid_hash_inventory", change_manifest=lambda m: m["sha256"].update({"../outside": private_marker}))
reject("sha256_mismatch", page, b"invented-next", private_marker.encode(), rehash=False)
reject("sha256_mismatch", "bars.csv", b"123.45678900", b"123.45678901", rehash=False)
reject("invalid_raw_symbols_or_bars", page, b'"MSFT":', b'"WRONG":')
missing_page = b'{"bars":{},"next_page_token":null,"currency":"USD"}\n'
reject("missing_raw_bars", "raw/page-000002.json", (source / "raw/page-000002.json").read_bytes(), missing_page)
reject("unexpected_session_timestamp", page, b"2024-01-03T05:00:00Z", b"2024-01-03T05:01:00Z")
reject("invalid_timestamp", page, b"2024-01-03T05:00:00Z", b"2024-01-03T05:00:00.000000001Z")
reject("duplicate_or_unordered_raw_bar", page, b"2024-01-03T05:00:00Z", b"2024-01-02T05:00:00Z")
reject("invalid_raw_ohlc", page, b'"h":124', b'"h":122')
reject("invalid_raw_volume", page, b'"v":1234567890', b'"v":-1')
reject("unsupported_vwap_precision", page, b'"vw":123.50', b'"vw":123.500000001')
reject("invalid_pagination", page, b'"invented-next"', b"null")
reject("invalid_pagination", "raw/page-000002.json", b"null", b'"invented-next"')
reject("raw_csv_mismatch", "bars.csv", b"123.45678900", b"123.45678901")
reject("raw_csv_mismatch", page, b"1.23456789e2", b"123.456789000000000001")
reject("market_inspect_failed", "bars.csv", b"123.45678900", b"123.456789000")
reject("unreadable_or_malformed_run_or_inspector", "bars.csv", b"123.45678900", private_marker.encode())
print("ALPACA-002 verifier checks passed (invented data only)")