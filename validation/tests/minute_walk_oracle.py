# SPDX-License-Identifier: Apache-2.0
"""Independent integer session ledger; compare the entire driver stream."""
import itertools
import math
import random
import statistics
import subprocess
import sys


def predict(mode, initial, testing, stride, gap, warm, policy, floor, *bars):
    profits = bars[::2]
    ends = list(itertools.accumulate(bars[1::2], initial=0))
    if (mode and stride < testing) or warm > initial + gap:
        return ['invalid']
    winners, held, decay, evidence = [], [], [], []
    work = 0
    for start in range(initial + gap, len(profits), stride):
        end = min(len(profits), start + testing)
        if end - start < testing:
            if policy == 2:
                return ['invalid']
            if policy == 0:
                break
        stop = start - gap
        left = stop - initial if mode == 1 else 0
        work += 2 * (ends[stop] - ends[left]) + ends[end] - ends[start - warm]
        pnl = {1: sum(profits[left:stop]), 2: 0}
        order = sorted((k for k in pnl if pnl[k] >= floor), key=lambda k: (-pnl[k], k))
        evidence.extend([ends[left]+1, ends[stop], ends[start-warm]+1, ends[start]+1, ends[end], len(order), *order])
        winners.append(order[0] if order else None)
        if order:
            train = pnl[order[0]]
            test = sum(profits[start:end]) if order[0] == 1 else 0
            evidence.extend([train * 10**8, test * 10**8])
            held.append(test)
            decay.append(train - test)
        if not mode:
            break
    if not winners:
        return ['invalid']
    pairs = [(a, b) for a, b in zip(winners, winners[1:]) if a and b]
    gains = sum(n > 0 for n in held)
    result = [len(winners), len(held), gains, len(pairs), sum(a != b for a, b in pairs),
              len(set(winners) - {None}), work, *evidence]
    if held:
        result.extend([statistics.mean(held)/100, statistics.median(held)/100, statistics.mean(decay)/100,
                       min(held)/100, max(held)/100, gains/len(held)])
    return result


def main(binary):
    rng = random.Random(10009)
    cases = []
    for i in range(1600):
        train = rng.randint(1, 4)
        gap = rng.randint(0, 2)
        test = rng.randint(1, 3)
        cases.append([i % 3 if i % 5 == 0 else 1 + i % 2, train, test,
                      rng.randint(1 if i % 4 == 0 else test, 5), gap, rng.randint(0, train+gap+int(i % 5 == 0)),
                      rng.randrange(3), rng.choice([-50, 0, 1, 3]),
                      *(v for _ in range(6) for v in (rng.randint(-8, 8), rng.randint(5, 9)))])
    data = ''.join(' '.join(map(str, case)) + '\n' for case in cases)
    lines = subprocess.check_output([binary], input=data, text=True, timeout=150).splitlines()
    valid = 0
    for case, line in zip(cases, lines, strict=True):
        expected = predict(*case)
        valid += expected != ['invalid']
        for a, b in zip(expected, line.split(), strict=True):
            if not (math.isclose(a, float(b), abs_tol=1e-14) if isinstance(a, float) else str(a) == b):
                raise AssertionError((case, expected, line))
    print('minute walk oracle:', valid, 'valid,', len(cases) - valid, 'invalid')


if __name__ == '__main__':
    main(sys.argv[1])
