#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Independently compose v1 sweep identities from declared fixture fields."""

from datetime import date, timedelta
from hashlib import sha256
from itertools import product
from pathlib import Path
import subprocess


def digest(*fields):
    wire = b""
    for field in fields:
        payload = str(field).encode("ascii")
        wire += str(len(payload)).encode("ascii") + b":" + payload
    return sha256(wire).hexdigest()


def main():
    root = Path(__file__).resolve().parents[2]
    binary = root / "build/bin/test_optimization"
    result = subprocess.run([binary], check=True, text=True, stdout=subprocess.PIPE, timeout=30)
    first, second, definition, completed, *rows, end = result.stdout.splitlines()
    replay = first.removeprefix("replay ")
    days = [date(2024, 1, 1) + timedelta(days=i) for i in range(24)]
    schedule = digest("market-opening-schedule-v1", 24,
                      *(field for day in days for field in (day, f"{day}T14:30:00Z")))
    assert replay == "936e57ed8d55af7f138c1a33e658b72e7ca26ffbc8021dd6d6b9e7a52da80fc1"
    assert second == f"opening {schedule}"
    finance = digest("test-strategy", 1, "fixed", "cash-constrained-next-open", 1, 1,
                     "scheduled-sample-returns-zero-risk-free-act365-v1",
                     1_000_000_000_000, "10000.00000000", 25_000_000, 3, 5, 252)
    axes = (("wait", 1, 2), ("shares", "1.25000000", "2.50000000"),
            ("enabled", "FALSE", "TRUE"), ("mode", "HOLD", "ALTERNATE"))
    definition_fields = ["market-optimization-definition-v1", finance, replay, schedule, "test-rule-v1", 1024, 60000, 4]
    for name, *values in axes:
        definition_fields.extend((name, len(values), *values))
    definition_fields.append(16)
    outcomes = []
    assert len(rows) == 16
    for ordinal, (values, row) in enumerate(zip(product(*(axis[1:] for axis in axes)), rows), 1):
        _, index, params, config, *execution = row.split()
        assert index == str(ordinal)
        assert params == digest("market-optimization-parameters-v1", "/".join(map(str, values)))
        assert config == digest("market-optimization-configuration-v1", finance, params)
        excluded = values[0] == 2 and values[-1] == "ALTERNATE"
        definition_fields += [config, "excluded" if excluded else "admitted"]
        if excluded:
            assert execution == []
            outcomes.append("excluded")
        else:
            trace, identity = execution  # Ada independently compared trace to a direct backtest.
            assert identity == digest("market-optimization-execution-v1", config, replay, schedule, trace)
            outcomes.extend(("executed", identity, trace))
    expected_definition = digest(*definition_fields)
    assert definition == f"definition {expected_definition}"
    assert completed == "completed " + digest("market-optimization-completed-v1", expected_definition, *outcomes)
    assert end == "qualification passed"
    print("optimization: Ada qualification and independent Python identity framing passed")


if __name__ == "__main__":
    main()