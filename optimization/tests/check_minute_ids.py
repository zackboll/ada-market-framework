# SPDX-License-Identifier: Apache-2.0
"""Independent Cartesian order and v1 framing; also check settlement via the Python ledger."""
from hashlib import sha256
from itertools import product
from subprocess import check_output
import sys

sys.path.insert(0, 'backtest/tests')
from portfolio_minute_oracle import MIN, START, UNIT, bar, oracle, replay as minute


def digest(kind, *fields):
    h = sha256()
    for text in (f'market-optimization-minute-{kind}-v1', *fields):
        data = str(text).encode('ascii')
        h.update(str(len(data)).encode('ascii') + b':' + data)
    return h.hexdigest()


def check(program):
    header, *rows = check_output([program], text=True).splitlines()
    replay, definition, result = header.split()
    doc = minute.calendar([(START-MIN, 7)])
    doc['timezone'] = 'UTC'
    req = minute.scope(START-MIN, START, START+5*MIN, 0)
    key = minute.key('A')
    prices = [(10, 10), (10, 10), (1, 10), (11, 11), (0, 0), (10, 12), (9, 13)]
    bars = [bar(key, START+(i-1)*MIN, o*UNIT, c*UNIT) for i, (o, c) in enumerate(prices) if o]
    # Ada Create has no serialized calendar bytes. Replace only the replay
    # field of the decoded-JSON oracle trace, preserving its length prefix.
    decoded = minute.oracle(doc, req, [key], bars)[0]
    assumptions = digest('assumptions', 'once', '1', 'fixed', 'CASH_CONSTRAINED_NEXT_ELIGIBLE_MINUTE_OPEN',
                         10000000000, '10.00000000', 100000000, 0, 0, 250)
    fields = [assumptions, replay, 'omit-3-2', 6, 42, 2, 'shares', 3, ' 3', ' 6', ' 10', 'signal', 2, ' 1', ' 2', 6]
    outcomes = []
    for (shares, signal), line in zip(product([3, 6, 10], [1, 2]), rows, strict=True):
        param, config, *execution = line.split()
        assert param == digest('parameters', f' {shares} {signal}'), 'parameters'
        assert config == digest('configuration', assumptions, param), 'assumptions/configuration'
        if (shares, signal) == (3, 2):
            assert not execution
            fields.extend([config, 'excluded'])
            outcomes.append('excluded')
        else:
            trace, identity = execution
            ledger, _, _, events, *_ = oracle(doc, req, [key], bars, {(signal+1, 1): shares*UNIT},
                                              10*UNIT, 100*UNIT, UNIT, 0, 0)
            expected = ledger.replace(decoded, replay, 1)
            assert trace == sha256(expected.encode('ascii')).hexdigest(), 'settlement'
            assert [e[0] for e in events if e[1] == 'FILLED'] == [7 if shares == 10 else 4 if signal == 1 else 6]
            assert identity == digest('execution', config, replay, trace), 'execution'
            fields.extend([config, 'admitted'])
            outcomes.extend(['executed', identity, trace])
    assert definition == digest('definition', *fields), 'definition'
    assert result == digest('completed', definition, *outcomes), 'completed'
    print('minute identities', replay, definition, result)


if __name__ == '__main__':
    check(sys.argv[1])
