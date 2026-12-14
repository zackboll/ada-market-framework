#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Profile bounded sequential Linux cases twice and require exact repeat identities."""

import argparse
import subprocess


def run(executable, n, r, block, paired):
    result = subprocess.run([executable, str(n), str(r), str(block), str(paired)],
                            capture_output=True, text=True, timeout=180, check=True)
    timing, identities = result.stdout.splitlines()
    sampling, analysis, sort, total, payload, rss = timing.split()
    return (*map(float, (sampling, analysis, sort, total)), int(payload), int(rss), identities)


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("executable")
args = parser.parse_args()
for n, r, block, paired in [(252, 1000, 1, False), (252, 10000, 5, False), (1260, 10000, 20, False),
                            (252, 10000, 5, True), (1260, 10000, 60, True)]:
    sample, analyze, sort, total, size, rss, ids = run(args.executable, n, r, block, paired)
    assert run(args.executable, n, r, block, paired)[-1] == ids
    print(f"source={n} replicates={r} horizon={n} samples={n*r} paired={paired} block={block} "
          f"sampling_s={sample:.4f} analysis_s={analyze:.4f} sort_s={sort:.4f} total_s={total:.4f} "
          f"replicates/s={r/total:.0f} samples/s={n*r/total:.0f} peak_rss_KiB={rss} payload_B={size}")
    print("  index_SHA256 experiment_SHA256:", ids, flush=True)