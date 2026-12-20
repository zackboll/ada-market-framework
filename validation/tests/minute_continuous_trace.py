# SPDX-License-Identifier: Apache-2.0
"""Reconstruct the Case A stream from the fixture, with selection-v2 as input."""
from hashlib import sha256


def framed(*fields):
    return ''.join(f'{len(str(x))}:{x}' for x in fields)


def digest(text):
    return sha256(text.encode('ascii')).hexdigest()


def date(day):
    return f'2024-01-0{day}'


def stamp(day, minute):
    return f'{date(day)}T14:{minute}:00Z'


def cash(value):
    return f'{value // 100}.{value % 100:02}000000'


KEY = ['synthetic', 'A', 'synthetic', 'raw', '1Min', 'USD', date(1)]


def replay(days, whole=False):
    if whole:
        data = framed('market-replay-minute-v1', stamp(1, 30), stamp(1, 30), stamp(3, 34), 0,
                      stamp(3, 35), 'allow-missing', 'continuous', 'UTC', date(1), date(3), '', 3)
        for day in days:
            data += framed(date(day), stamp(day, 30), stamp(day, 35))
    else:
        data = framed('market-replay-minute-slice-v1')
    data += framed(1, *KEY, 5 * len(days))
    for j, day in enumerate(days):
        for i in range(5):
            label = stamp(day, 30+i)
            price = 1100 if day == 3 else 1000
            close = price * 11 // 10 if i == 4 else price
            csv = ','.join(['A', label, cash(price), cash(close), cash(price), cash(close),
                            cash(100), 'synthetic', 'synthetic', 'raw'])
            data += framed(5*j+i+1, day)
            if not whole:
                data += framed(date(day), 'EVALUATION')
            data += framed(label, stamp(day, 31+i), csv)
    return digest(data)


def ledger():
    zero, ten, hundred = cash(0), cash(1000), cash(10000)
    data = framed('market-portfolio-minute-segmented-v1', replay([2, 3]),
                  'CASH_CONSTRAINED_NEXT_ELIGIBLE_MINUTE_OPEN', 'weighted-average-usd-v1',
                  hundred, ten, zero, 0, 0, 1, *KEY, 10)
    for day in (2, 3):
        price = 1000 if day == 2 else 1100
        for i in range(5):
            seq = 5 * (day - 2) + i + 1
            for opening in ([0, 1] if i == 0 else [i+1] if i < 4 else []):
                n = 5 * (day - 2) + opening + 1
                data += framed('opening', n, date(day), day, stamp(day, 30+opening))
                if n == 3:
                    data += framed('FILLED', 1, 1, ten, 'BUY', ten, ten, ten, hundred,
                                   zero, zero, zero, zero, zero, ten, hundred, zero, zero, hundred, zero, zero)
            mark = price * 11 // 10 if i == 4 else price
            equity = mark * 10
            account = ([hundred, zero, zero, zero, zero, hundred, zero, zero, zero, zero] if seq == 1 else
                       [zero, hundred, zero, cash(equity - 10000), cash(equity), cash(equity), zero, zero, hundred, zero])
            data += framed('release', seq, stamp(day, 31+i), 'EVALUATION', seq, cash(mark), 'fresh',
                           *account, 0, 0, {0: ten, 4: zero}.get(i, ''))
    return data + framed('final', ten, hundred, zero, cash(12100), cash(2100), 10, zero, 10, zero,
                         0, 10, 10, 10, 4, 1, 0, 0, 0, 1, 1, 0, 0, *account, cash(2100))


def check_trace(line, kind, identity, trace_id):
    # Only opaque upstream identities are supplied by the experiment. Rebuild
    # every new field, including cancellation and terminal intentions.
    fields = []
    rest = line
    for _ in range(28):
        size, payload = rest.split(':', 1)
        fields.append(payload[:int(size)])
        rest = payload[int(size):]
    param, config = fields[9:11]
    expected = framed('market-continuous-minute-trace-v1',
                      'fund-once/retire-before-replacement/isolated-warm-up/keep-eof', ' 2',
                      ' 1', ' 6', ' 10', replay([2]), fields[7], ' 1', param, config, ' 1',
                      ' 1', ' 5', stamp(2, 34), stamp(2, 35), ' 0.00000000', ' 10.00000000', 'FALSE',
                      ' 2', ' 11', ' 15', replay([3]), fields[23], ' 1', param, config, ' 0') + ledger()
    assert expected == line and digest(expected) == trace_id, 'Case A trace bytes'
    start = 6 if kind == 'ROLLING' else 1
    plan = framed('market-validation-minute-plan-v1', kind, ' 1', ' 15', ' 1', ' 1', ' 1', ' 0', ' 0', 'REJECT',
                  *(f' {x}' for x in [1, 1, 5, 6, 6, 10, start, start, 10, 11, 11, 15]))
    assert digest(framed('market-validation-minute-continuous-v1', replay([1, 2, 3], True),
                         digest(plan), trace_id)) == identity, 'Case A validation identity'
