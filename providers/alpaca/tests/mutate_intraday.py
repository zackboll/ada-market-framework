# SPDX-License-Identifier: Apache-2.0
"""Compile each deliberate fault in a disposable export of a committed tree.

Run from the repository root using `alr -n exec -- python3 -B
providers/alpaca/tests/mutate_intraday.py`. No working sources are edited.
"""

import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import time

PROVIDER = "providers/alpaca/src/alpaca-"
ADAPTER = "storage/alpaca/src/alpaca-storage_import.adb"
PROBE = "providers/alpaca/tests/intraday_tests.gpr"
CLI = "gpr/market_storage_cli.gpr"
WORKER = "services/market_data/src/service/market-data_access-worker.adb"
EXPORT = ("services/market_data/tests/test_export_import.py", "ExportImport.test_daily_exports_refuse_minute_archive")
PRICES = ("providers/alpaca/tests/test_prices.py", "Prices.test_oracle")


def intraday(name):
    return ("providers/alpaca/tests/test_intraday.py", "Intraday.test_" + name)


MUTATIONS = [
    ("daily-import-key", ADAPTER, 'SIP, Raw, Requests.Timeframe_Image (Profile)', 'SIP, Raw, "1Day"',
     CLI, intraday("storage_oracle"), "conflict"),
    ("accept-nonaligned-page", PROVIDER + "pages.adb",
     'Requests.Normalize_Label\n                           (Requests.Timeframe (Config), Text (Doc, Field (Doc, Row, "t")))',
     'Times.Normalize (Text (Doc, Field (Doc, Row, "t")))', PROBE, intraday("alignment"), "AssertionError"),
    ("store-interval-end", PROVIDER + "pages.adb", '(Symbol, Stamp, Field_Price ("o")',
     '(Symbol, (if Requests.Timeframe_Image (Requests.Timeframe (Config)) = "1Min"\n'
     '                                     then Times.Minute_End (Stamp) else Stamp), Field_Price ("o")',
     PROBE, intraday("archive_oracle"), "AssertionError"),
    ("collect-unfinished", PROVIDER + "collector.adb", "      Requests.Check_Completed (Config, Started);\n", "",
     PROBE, intraday("unfinished"), "AssertionError"),
    ("skip-cross-page-order", PROVIDER + "pages.adb",
     "Require (Series.Is_Empty or else Stamp > Market.Bars.Timestamp (Series.Last_Element),",
     "Require (Page_Count = 0 or else Series.Is_Empty or else Stamp > Market.Bars.Timestamp (Series.Last_Element),",
     PROBE, intraday("order"), "AssertionError"),
    ("allow-duplicate", PROVIDER + "pages.adb", "Stamp > Market.Bars.Timestamp (Series.Last_Element)",
     "Stamp >= Market.Bars.Timestamp (Series.Last_Element)", PROBE, intraday("duplicate"), "AssertionError"),
    ("manifest-profile-inconsistency", ADAPTER,
     '         Expect (Integer_64 (Doc, Member ("schema_version")) = Long_Long_Integer (Version) and then\n'
     '                 String_Field ("parser") = Datasets.Parser_Identity (Profile), "invalid_manifest_identity");\n',
     "", PROBE, intraday("manifest_profile"), "AssertionError"),
    ("ignore-raw-csv", ADAPTER, 'Expect (CSV_Bar = Raw_Bar, "raw_csv_mismatch");',
     "null;", PROBE, intraday("raw_csv_disagreement"), "AssertionError"),
    ("allow-minute-legacy-export", WORKER,
     "Require_Daily (Request);\n            if Rows.Length", "null;\n            if Rows.Length",
     "services/market_data/tests/service_tls.gpr", EXPORT, "minute archive escaped daily export"),
    ("allow-minute-versioned-export", WORKER,
     "Require_Daily (Request);\n             if Source.Observations", "null;\n             if Source.Observations",
     "services/market_data/tests/service_tls.gpr", EXPORT, "minute archive escaped daily export"),
    ("allow-minute-replay", "replay/src/market-replay.adb", ' or else Key.Timeframe /= "1Day"', "",
     "replay/tests/replay_tests.gpr", ("build/bin/test_replay",), "unexpected admission"),
    # Match the oracle's exact first discrepancy, not just a failing exit.
    ("price-slice-bounds", PROVIDER + "pages.adb", "Significant : constant String (1 .. Right - Left + 1)",
     "Significant : constant String", PROBE, PRICES,
     "1Day 0.1234e3: expected 12340000000, got reject: price exceeds the supported range"),
    ("price-point-left", PROVIDER + "pages.adb", "Places := Right - Left + 1 + Scale;",
     "Places := Right - Left + Scale;", PROBE, PRICES,
     "1Day 123.4: expected 12340000000, got 1234000000"),
    ("price-exponent-sign", PROVIDER + "pages.adb", "if Negative_Exponent then",
     "if not Negative_Exponent then", PROBE, PRICES,
     "1Day 1.234e2: expected 12340000000, got 1234000"),
    ("price-accept-ninth", PROVIDER + "pages.adb", "Places := Right - Left + 1 + Scale;",
     "Scale := Integer'Max (Scale, -8);\n         Places := Right - Left + 1 + Scale;", PROBE, PRICES,
     "1Day 0.000000001: expected None, got 1"),
    ("price-accept-overflow", PROVIDER + "pages.adb", 'Require (Places <= 10, "price exceeds the supported range");',
     "if Places > 10 then return Market.Bars.Price'Last; end if;", PROBE, PRICES,
     "1Day 10000000000: expected None, got 999999999999999999"),
    ("price-drop-last", PROVIDER + "pages.adb", "Significant (Places + 1 .. Significant'Last)",
     "Significant (Places + 1 .. Significant'Last - 1) & '0'", PROBE, PRICES,
     "1Day 123.4: expected 12340000000, got 12300000000"),
]


def run(root, args, **kwargs):
    return subprocess.run(args, cwd=root, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          timeout=180, **kwargs)


def private_dependencies(root):
    # Alire may expose shared, writable dependency build directories. Copy
    # source and configuration so no concurrent toolchain or GPR build can
    # replace the ALIs or objects used by these controls.
    paths = [root / "gpr"]
    for entry in os.environ["GPR_PROJECT_PATH"].split(os.pathsep):
        source = Path(entry).resolve()
        if not any(source.glob("sparrow_*.gpr")):
            continue
        target = root / "build" / "dependencies" / source.name
        shutil.copytree(source, target, ignore=shutil.ignore_patterns("obj", "lib", "alire", "*.ali", "*.o"))
        paths.append(target)
    assert len(paths) > 1, "run inside the pinned Alire environment"
    os.environ["GPR_PROJECT_PATH"] = os.pathsep.join(map(str, paths))


def build(root, project, *, fresh=False):
    if fresh:
        # Repeated changes to the same body must not depend on GNAT's
        # timestamp resolution or reuse an already linked clean probe.
        # Only discard framework outputs in this disposable export;
        # build/dependencies contains the independent Sparrow copies.
        for directory in ("obj", "lib", "bin"):
            shutil.rmtree(root / "build" / directory)
    result = run(root, ["gprbuild", "-p", "-j8", "-P", project])
    assert result.returncode == 0, result.stdout


def test(root, args):
    return run(root, ["python3", "-B", *args] if args[0].endswith(".py") else ["./" + args[0]])


def replace_source(path, data):
    # GNAT dependency timestamps have one-second resolution. A restore and
    # the next mutation of the same unit must not share a timestamp.
    until = path.stat().st_mtime_ns // 1_000_000_000 + 1
    while time.time() < until:
        time.sleep(0.05)
    path.write_bytes(data)


def main():
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    with tempfile.TemporaryDirectory(prefix="amf-intraday-mutate-", dir="/tmp") as tmp:
        root = Path(tmp)
        # git archive includes only reviewed repository contents, never local
        # configurations, credentials, databases, tool caches, or logs.
        with subprocess.Popen(["git", "archive", head], stdout=subprocess.PIPE) as source:
            with tarfile.open(fileobj=source.stdout, mode="r|*") as archive:
                archive.extractall(root, filter="data")
            assert source.wait() == 0
        private_dependencies(root)
        for project in dict.fromkeys(m[4] for m in MUTATIONS):
            build(root, project)
        for args in dict.fromkeys(m[5] for m in MUTATIONS):
            clean = test(root, args)
            assert clean.returncode == 0, clean.stdout
        print(f"clean controls passed for {head}", flush=True)
        for label, file, old, new, project, args, message in MUTATIONS:
            source = root / file
            original = source.read_bytes()
            assert original.count(old.encode()) == 1, label
            modified = original.replace(old.encode(), new.encode())
            if label == "allow-minute-versioned-export":
                # Model a would-be relabeler that supplies v1 metadata to the
                # v1 encoder as well as ignoring the typed worker guard.
                for before, after in [
                    (b"=> Source.Parser,", b'=> To_Unbounded_String ("alpaca-stock-bars/1+sparrow_json/1.0.0"),'),
                    (b"=> Source.Manifest_Schema_Version,", b"=> 1,"),
                ]:
                    assert modified.count(before) == 1
                    modified = modified.replace(before, after)
            replace_source(source, modified)
            try:
                build(root, project, fresh=args == PRICES)
                result = test(root, args)
                if args == PRICES:
                    assert result.returncode == 1 and any(
                        line.startswith("AssertionError: ") and line.endswith(" : " + message)
                        for line in result.stdout.splitlines()), (label, result.stdout)
                else:
                    assert result.returncode != 0 and message in result.stdout, (label, result.stdout)
                print(f"{label}: compiled, rejected by {args[-1]}", flush=True)
            finally:
                replace_source(source, original)
                build(root, project, fresh=args == PRICES)


if __name__ == "__main__":
    main()
