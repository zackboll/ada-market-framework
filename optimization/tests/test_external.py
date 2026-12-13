#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Build a separate synthetic Ada application using only named GPR imports."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--gprbuild", required=True)
parser.add_argument("--jobs", required=True)
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
examples = root / "examples/ada"
names = ("example_optimization_fixed", "example_optimization_account", "example_optimization_analysis")

with tempfile.TemporaryDirectory(prefix="market-external-optimization-") as scratch:
    target = Path(scratch)
    shutil.copyfile(Path(__file__).with_name("external_optimization.gpr"), target / "external_optimization.gpr")
    for filename in [f"{name}.adb" for name in names] + [
        "optimization_data.ads", "optimization_data.adb", "optimization_allocation.ads", "optimization_allocation.adb"
    ]:
        shutil.copyfile(examples / filename, target / filename)
    environment = dict(os.environ, GPR_PROJECT_PATH=str(root / "gpr"))
    subprocess.run([args.gprbuild, "-p", f"-j{args.jobs}", "-P", target / "external_optimization.gpr"],
                   cwd=root, env=environment, check=True, timeout=120)
    for name in names:
        result = subprocess.run([target / "bin" / name], cwd=target, check=True, capture_output=True, timeout=30)
        if result.stderr or result.stdout != (examples / "expected" / f"{name}.txt").read_bytes():
            raise SystemExit(f"external optimization: unexpected output from {name}")
        if name == "example_optimization_analysis":
            print(f"external optimization: {name} agrees with checked output")
            continue
        parallel = subprocess.run([target / "bin" / name, "4"], cwd=target, check=True, capture_output=True, timeout=30)
        stable, profile = parallel.stdout.split(b"Sequential identity matches; ")
        if parallel.stderr or stable != result.stdout or not profile.startswith(b"effective workers= 4 wall_s="):
            raise SystemExit(f"external optimization: unexpected parallel output from {name}")
        print(f"external optimization: {name} agrees with checked output in both modes")