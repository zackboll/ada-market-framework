#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Compile an external application using named public projects and synthetic data only."""

import argparse
import difflib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--gprbuild", required=True)
parser.add_argument("--jobs", required=True)
kind = parser.add_mutually_exclusive_group()
kind.add_argument("--sensitivity", action="store_true")
kind.add_argument("--continuous", action="store_true")
kind.add_argument("--continuous-sensitivity", action="store_true")
kind.add_argument("--regimes", action="store_true")
kind.add_argument("--benchmarks", action="store_true")
kind.add_argument("--overfitting", action="store_true")
kind.add_argument("--statistics", action="store_true")
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
examples = root / "examples/ada"

with tempfile.TemporaryDirectory(prefix="market-external-validation-") as scratch:
    target = Path(scratch)
    variant = ("statistics" if args.statistics or args.overfitting else "continuous" if args.continuous or args.benchmarks or args.continuous_sensitivity or args.regimes else
               "sensitivity" if args.sensitivity else "validation")
    project = f"external_{variant}.gpr"
    main = ("example_overfitting" if args.overfitting else "example_regimes" if args.regimes else "example_benchmarks" if args.benchmarks else "example_continuous_sensitivity" if args.continuous_sensitivity
            else f"example_{variant}")
    template = Path(__file__).with_name(project)
    (target / project).write_text(template.read_text().replace("example_statistics.adb", f"{main}.adb").replace("example_continuous.adb", f"{main}.adb"))
    sources = (f"{main}.adb",)
    if args.continuous_sensitivity or args.regimes:
        sources += ("continuous_data.ads", "continuous_data.adb")
    elif args.continuous or args.sensitivity or args.benchmarks:
        sources += ("sensitivity_data.ads", "sensitivity_data.adb")
        if args.continuous or args.benchmarks:
            sources += ("continuous_data.ads", "continuous_data.adb")
    elif not args.statistics and not args.overfitting:
        sources += ("validation_data.ads", "validation_data.adb", "optimization_data.ads",
                    "optimization_data.adb", "optimization_allocation.ads", "optimization_allocation.adb")
    for filename in sources:
        shutil.copyfile(examples / filename, target / filename)
    environment = dict(os.environ, GPR_PROJECT_PATH=str(root / "gpr"))
    subprocess.run([args.gprbuild, "-p", f"-j{args.jobs}", "-P", target / project],
                   cwd=root, env=environment, check=True, timeout=120)
    result = subprocess.run([target / "bin" / main], cwd=target,
                            check=True, capture_output=True, timeout=30)
    expected = (examples / "expected" / f"{main}.txt").read_bytes()
    if result.stderr:
        raise SystemExit(result.stderr.decode(errors="replace"))
    if result.stdout != expected:
        print("".join(difflib.unified_diff(expected.decode().splitlines(keepends=True),
                                         result.stdout.decode().splitlines(keepends=True),
                                         fromfile="expected", tofile="observed")))
        raise SystemExit("external validation: unexpected example output")
    print("external validation: named GPR consumer agrees with checked output")
