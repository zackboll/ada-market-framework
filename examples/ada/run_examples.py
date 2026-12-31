#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run the compiled API examples and check their output (MARKET-DOC-008).

usage: run_examples.py [--storage]

Without ``--storage``, runs the examples built by ``api_examples.gpr``; with
it, the SQLite examples built by ``storage_example.gpr``, which need Alire.
Run the matching ``make`` target, which builds them first. Each example runs
twice, from the repository root. Both runs must exit with status 0, write
nothing to standard error and print exactly ``expected/<name>.txt``. The
storage examples each get a new database in a new owner-only temporary directory
outside the checkout for each run.
"""
from __future__ import annotations

import argparse
import difflib
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BIN = ROOT / "build" / "bin"
DATASET = "tests/fixtures/synthetic_bars.csv"
DATABASE = "{database}"

# Example name -> arguments. Each set must equal the Main list of its project.
EXAMPLES = {
    "api_examples.gpr": {
        "example_bar": [],
        "example_dataset": [DATASET],
        "example_indicators": [],
        "example_replay": [],
        "example_minute_replay": [],
        "example_minute_strategy": [],
        "example_minute_backtest": [],
        "example_minute_portfolio": [],
        "example_minute_account_feedback": [],
        "example_minute_allocation": [],
        "example_minute_performance": [],
        "example_minute_benchmarks": [],
        "example_minute_optimization": [],
        "example_minute_optimization_analysis": [],
        "example_minute_validation": [],
        "example_minute_continuous": [],
        "example_minute_continuous_sensitivity": [],
        "example_minute_continuous_benchmarks": [],
        "example_minute_statistics": [],
        "example_minute_regimes": [],
        "example_minute_stability": [],
        "example_minute_walk": [],
        "example_strategy": [],
        "example_account_feedback": [],
        "example_portfolio_allocation": [],
        "example_optimization_fixed": [],
        "example_optimization_account": [],
        "example_optimization_analysis": [],
        "example_validation": [],
        "example_sensitivity": [],
        "example_continuous": [],
        "example_continuous_sensitivity": [],
        "example_regimes": [],
        "example_benchmarks": [],
        "example_overfitting": [],
        "example_statistics": [],
    },
    "storage_example.gpr": {
        "example_storage": [DATABASE, DATASET],
        "example_intraday_storage": [DATABASE],
        "example_minute_plan": [DATABASE],
        "example_daily_research": [DATABASE, "examples/data/tutorial_daily.csv"],
        "example_minute_research": [DATABASE, "examples/data/tutorial_minute.csv"],
    },
}


class ExampleError(Exception):
    pass


def project_mains(project: Path) -> set[str]:
    text = project.read_text(encoding="utf-8")
    match = re.search(r"for\s+Main\s+use\s*\(([^)]*)\)", text, re.I)
    if not match:
        raise ExampleError(f"{project.name}: no Main list")
    return {Path(name).stem for name in re.findall(r'"([^"]+)"', match.group(1))}


def consistency() -> None:
    """Every example source has one project, one argument list and one expected output."""
    known: set[str] = set()
    for project, examples in EXAMPLES.items():
        mains = project_mains(HERE / project)
        if mains != set(examples):
            raise ExampleError(f"{project}: Main list {sorted(mains)} differs from this script's "
                               f"{sorted(examples)}")
        known |= mains
    sources = {p.stem for p in HERE.glob("example_*.adb")}
    expected = {p.stem for p in (HERE / "expected").glob("*.txt")}
    generator = HERE.parent / "data" / "generate.py"
    result = subprocess.run([sys.executable, "-B", str(generator), "--check"],
                            capture_output=True, text=True, check=False)
    if result.returncode != 0:
        raise ExampleError(f"tutorial datasets: {result.stderr.strip()}")
    if sources != known or expected != known:
        raise ExampleError(f"example sources {sorted(sources)}, expected outputs {sorted(expected)} "
                           f"and projects {sorted(known)} must name the same examples")


def run_once(name: str, arguments: list[str]) -> bytes:
    with tempfile.TemporaryDirectory(prefix="market-example-") as directory:
        argv = [str(BIN / name)] + [str(Path(directory) / "example.sqlite") if a == DATABASE else a
                                    for a in arguments]
        result = subprocess.run(argv, cwd=ROOT, capture_output=True, timeout=120, check=False)
    if result.returncode != 0 or result.stderr:
        raise ExampleError(f"{name}: exit status {result.returncode}; standard error:\n"
                           + result.stderr.decode("utf-8", "replace"))
    return result.stdout


def check(name: str, arguments: list[str]) -> None:
    expected = (HERE / "expected" / f"{name}.txt").read_bytes()
    first, second = run_once(name, arguments), run_once(name, arguments)
    if first != second:
        raise ExampleError(f"{name}: two runs printed different output")
    if first != expected:
        diff = difflib.unified_diff(expected.decode().splitlines(), first.decode().splitlines(),
                                    f"expected/{name}.txt", "actual output", lineterm="")
        raise ExampleError(f"{name}: output differs from expected/{name}.txt\n" + "\n".join(diff))
    print(f"examples: {name}: output equals expected/{name}.txt in 2 runs")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--storage", action="store_true",
                        help="run the SQLite example (built with Alire) instead of the others")
    args = parser.parse_args(argv)
    try:
        consistency()
        examples = EXAMPLES["storage_example.gpr" if args.storage else "api_examples.gpr"]
        for name, arguments in examples.items():
            check(name, arguments)
    except (ExampleError, OSError, subprocess.TimeoutExpired) as error:
        print(f"examples: FAILED: {error}", file=sys.stderr)
        return 1
    print(f"examples: {len(examples)} passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
