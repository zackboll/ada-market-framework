# SPDX-License-Identifier: Apache-2.0
"""Linux wall time and child peak RSS for the checked synthetic campaign."""
from pathlib import Path
import resource
import statistics
import sys
import time

from minute_validation_oracle import check

program = Path(sys.argv[1])
elapsed = []
for _ in range(5):
    start = time.monotonic()
    check(program)
    elapsed.append(time.monotonic() - start)
print(f'median={statistics.median(elapsed):.4f} s peak_rss={resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss} KiB')
