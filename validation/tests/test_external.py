#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Compile an external application using named public projects and synthetic data only."""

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

with tempfile.TemporaryDirectory(prefix="market-external-validation-") as scratch:
    target = Path(scratch)
    project = "external_validation.gpr"
    shutil.copyfile(Path(__file__).with_name(project), target / project)
    for filename in (
        "example_validation.adb", "validation_data.ads", "validation_data.adb",
        "optimization_data.ads", "optimization_data.adb", "optimization_allocation.ads", "optimization_allocation.adb",
    ):
        shutil.copyfile(examples / filename, target / filename)
    environment = dict(os.environ, GPR_PROJECT_PATH=str(root / "gpr"))
    subprocess.run([args.gprbuild, "-p", f"-j{args.jobs}", "-P", target / project],
                   cwd=root, env=environment, check=True, timeout=120)
    result = subprocess.run([target / "bin/example_validation"], cwd=target,
                            check=True, capture_output=True, timeout=30)
    if result.stderr or result.stdout != (examples / "expected/example_validation.txt").read_bytes():
        raise SystemExit("external validation: unexpected example output")
    print("external validation: named GPR consumer agrees with checked output")
