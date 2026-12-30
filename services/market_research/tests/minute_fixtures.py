# SPDX-License-Identifier: Apache-2.0
"""Invented minute databases, calendars and configurations for the research terminal."""
from datetime import datetime, timedelta, timezone
from decimal import Decimal
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'app/backtest/tests'))
from test_research import make_db, write_private

FIELDS = ('provider', 'symbol', 'feed', 'adjustment', 'timeframe', 'currency', 'asof')
UNIT = 10**8
MINUTE = timedelta(minutes=1)
TOKEN = 'b0123456789ABCDF' * 4


def stamp(time):
    return time.strftime('%Y-%m-%dT%H:%M:%SZ')


def utc(text):
    return datetime.strptime(text, '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=timezone.utc)


def later(text, seconds):
    return stamp(utc(text) + timedelta(seconds=seconds))


def money(ticks):
    """Canonical eight-place text of integer ticks."""
    sign = '-' if ticks < 0 else ''
    return f'{sign}{abs(ticks) // UNIT}.{abs(ticks) % UNIT:08}'


def ticks(value):
    result = Decimal(value) * UNIT
    assert result == int(result), value
    return int(result)


def key(symbol, asof='2024-01-02'):
    return ('synthetic', symbol, 'synthetic', 'raw', '1Min', 'USD', asof)


def calendar(sessions, through=None):
    """Sessions are (date, [(open label, minutes), ...])."""
    return dict(schema_version=2, calendar_id='invented-minute-v2', timezone='America/New_York',
                from_date=sessions[0][0], through_date=through or sessions[-1][0],
                sessions=[dict(date=day, intervals=[dict(open_utc=start, close_utc=later(start, 60 * count))
                                                    for start, count in spans]) for day, spans in sessions])


def schedule(document):
    """(session day, calendar interval ordinal, label) of every scheduled minute."""
    ordinal, result = 0, []
    for session in document['sessions']:
        for span in session['intervals']:
            ordinal += 1
            at = utc(span['open_utc'])
            while at < utc(span['close_utc']):
                result.append((session['date'], ordinal, stamp(at)))
                at += MINUTE
    return result


def bar(series, label, opened, close, high=None, low=None, volume='1'):
    values = [ticks(opened), ticks(high or max(Decimal(opened), Decimal(close))),
              ticks(low or min(Decimal(opened), Decimal(close))), ticks(close), ticks(volume)]
    return (*series, label, *values)


def config(directory, document, keys, first, evaluation, last, strategy, *, lag=0, policy='complete',
           capital='100.00000000', ceiling='10.00000000', fixed='0.00000000', rate=0, slippage=0, sessions=250):
    return dict(schema_version=2, database=str(directory / 'invented.db'), calendar=str(directory / 'calendar.json'),
                series=[dict(zip(FIELDS, k)) for k in keys], replay_start=first, evaluation_start=evaluation,
                replay_end=last, availability_lag_seconds=lag, availability_cutoff=later(last, 60 + lag),
                missing_policy=policy, strategy=strategy, starting_capital=capital, maximum_target_quantity=ceiling,
                fixed_commission=fixed, commission_bps=rate, slippage_bps=slippage, sessions_per_year=sessions)


def buy_hold(shares):
    return dict(type='buy_hold', parameters=dict(target_shares=shares))


def dual_sma(fast, slow, shares):
    return dict(type='dual_sma', parameters=dict(fast_period=fast, slow_period=slow, target_shares=shares))


def rsi(period, entry, leave, shares):
    return dict(type='rsi', parameters=dict(period=period, entry_threshold=entry, exit_threshold=leave, target_shares=shares))


def provision(directory, cfg, document, rows):
    directory = Path(directory)
    write_private(directory / 'calendar.json', json.dumps(document, separators=(',', ':')))
    write_private(directory / 'research-token', TOKEN + '\n')
    if not Path(cfg['database']).exists():
        make_db(Path(cfg['database']), rows)
    return write_private(directory / 'minute.json', cfg)


def fixture_a(directory):
    """Strict timing: decisions at 14:32 and 14:33 fill only at 14:33 and 14:34."""
    day = '2024-01-02'
    document = calendar([(day, [(day + 'T14:30:00Z', 5)])])
    labels = [f'{day}T14:3{i}:00Z' for i in range(5)]
    rows = [bar(key('INVENTA'), *values) for values in zip(
        labels, (10, 10, 11, 10, 9), (10, 11, 10, 9, 8), (10, 12, 11, 10, 9), (9, 10, 10, 9, 8), range(100, 600, 100))]
    cfg = config(directory, document, [key('INVENTA')], labels[0], labels[1], labels[4], dual_sma(1, 2, '1.00000000'))
    return cfg, document, rows


def fixture_b(directory):
    """The split sessions of examples/ada/example_minute_performance.adb."""
    a, b, c = '2024-01-02', '2024-01-03', '2025-01-01'
    document = calendar([(a, [(a + 'T14:30:00Z', 2), (a + 'T23:59:00Z', 2)]), (b, [(b + 'T00:02:00Z', 2)]),
                         (c, [(c + 'T14:30:00Z', 1)])])
    labels = [label for _, _, label in schedule(document)]
    rows = [bar(key('A'), label, 50 if i == 1 else 100, close, 125, 50)
            for i, (label, close) in enumerate(zip(labels, (100, 100, 120, 110, 88, 99, 121), strict=True))]
    cfg = config(directory, document, [key('A')], labels[0], labels[0], labels[-1], buy_hold('1.00000000'), ceiling='1.00000000')
    return cfg, document, rows


def fixture_c(directory):
    """Three instruments that compete for cash. Two minutes of warm-up, a break,
    missing openings, fees, adverse slippage, a stale mark and an open target."""
    day = '2024-01-02'
    document = calendar([(day, [(day + 'T14:30:00Z', 7), (day + 'T15:00:00Z', 5)])])
    labels = [label for _, _, label in schedule(document)]
    paths = {'AAA': [(10, 10), (10, 9), (9, 11), (11, 12), (12, 11), (11, 9), (9, 8), (8, 9), (9, 11), (11, 12), (12, 13), (13, 14)],
             'BBB': [(20, 20), (20, 19), (19, 22), (22, 24), None, (24, 25), (25, 26), None, (26, 27), (27, 24), (24, 22), (22, 21)],
             'CCC': [(5, 5), (5, 4), (4, 5), (5, 6), (6, 7), (7, 8), (8, 9), (9, 8), None, (7, 6), (6, 9), None]}
    rows = [bar(key(symbol), label, item[0] + Decimal('0.01000003'), item[1] + Decimal('0.00000007'))
            for symbol, values in paths.items() for label, item in zip(labels, values, strict=True) if item]
    cfg = config(directory, document, [key(s) for s in ('CCC', 'AAA', 'BBB')], labels[0], labels[2], labels[-1],
                 dual_sma(1, 2, '2.12500000'), policy='allow-missing', capital='75.00000000', fixed='0.13000000', rate=37,
                 slippage=23)
    return cfg, document, rows


def fixture_long(directory):
    """200 overnight sessions of two minutes, so that every view and the fill
    ledger cross a page. AAA is complete, BBB sparse and CCC never observed."""
    start = datetime(2024, 1, 2, 23, 59, tzinfo=timezone.utc)
    document = calendar([(str((start + timedelta(days=n)).date()), [(stamp(start + timedelta(days=n)), 2)]) for n in range(200)])
    labels = [label for _, _, label in schedule(document)]
    rows = [bar(key('AAA'), label, 10 + n % 5, 10 + (n * 3) % 7) for n, label in enumerate(labels)]
    rows += [bar(key('BBB'), label, 20 + n % 3, 20 + (n * 5) % 9) for n, label in enumerate(labels) if n % 4 != 1]
    cfg = config(directory, document, [key(s) for s in ('AAA', 'BBB', 'CCC')], labels[0], labels[3], labels[-1],
                 dual_sma(1, 2, '1.50000000'), policy='allow-missing', capital='45.00000000', fixed='0.01000000', rate=5, slippage=9, lag=1)
    return cfg, document, rows


def fixture_epoch(directory):
    """The minute of the Unix epoch is unscheduled, between two sessions."""
    document = calendar([('1969-12-31', [('1969-12-31T23:59:00Z', 1)]), ('1970-01-01', [('1970-01-01T00:01:00Z', 3)])])
    labels = [label for _, _, label in schedule(document)]
    rows = [bar(key('A'), label, 10, 12 + n) for n, label in enumerate(labels)]
    cfg = config(directory, document, [key('A')], labels[0], labels[0], labels[-1], dict(type='cash', parameters={}), lag=1)
    return cfg, document, rows


def fixture_funded(directory):
    """The long replay with enough capital for a BBB sale across pages 1–2."""
    cfg, document, rows = fixture_long(directory)
    return cfg | dict(starting_capital='50.00000000'), document, rows


def fixture_half(directory):
    cfg, document, rows = fixture_a(directory)
    rows[3] = bar(key('INVENTA'), '2024-01-02T14:33:00Z', Decimal('1.00000003'), 9)
    return cfg | dict(strategy=buy_hold('0.50000000'), slippage_bps=1), document, rows


def fixture_equal(directory):
    """One release per session. Two 10% losses ($10, $20) with different peaks."""
    days = [f'2024-01-{n:02}' for n in range(2, 9)]
    labels = [day + 'T14:30:00Z' for day in days]
    document = calendar([(day, [(label, 1)]) for day, label in zip(days, labels)])
    rows = [bar(key('A'), label, 100, close) for label, close in zip(labels, [100, 90, 100, 100, 200, 180, 200])]
    return config(directory, document, [key('A')], labels[0], labels[0], labels[-1], buy_hold('1.00000000')), document, rows


def fixture_deferral(directory):
    """The allocation example of docs/intraday-benchmarks.md."""
    day = '2024-01-02'
    document = calendar([(day, [(day + 'T14:30:00Z', 5)])])
    labels = [label for _, _, label in schedule(document)]
    rows = [bar(key('A'), label, *item) for label, item in zip(labels, [(10, 10), (1, 10), (11, 10), None, (10, 11)]) if item]
    cfg = config(directory, document, [key('A')], labels[0], labels[0], labels[-1], buy_hold('1.00000000'), policy='allow-missing',
                 fixed='1.00000000')
    return cfg, document, rows


def fixture_zero(directory):
    """All cash buys 0.4 shares, whose value rounds to zero at the lowest
    price and then returns: a zero denominator from a valid configuration."""
    days = ['2024-01-02', '2024-01-03', '2024-01-04']
    document = calendar([(day, [(day + 'T14:30:00Z', 2)]) for day in days])
    labels = [label for _, _, label in schedule(document)]
    low = Decimal('0.00000001')
    rows = [bar(key('A'), label, *item) for label, item in zip(labels, [(1, 1), (1, 1), (1, 1), (1, low), (low, 1), (1, 2)], strict=True)]
    cfg = config(directory, document, [key('A')], labels[0], labels[0], labels[-1], dict(type='cash', parameters={}), capital='0.40000000')
    return cfg, document, rows


def fixture_near(directory):
    """Wealth ratios that differ from one by less than any floating type holds."""
    day = '2024-01-02'
    document = calendar([(day, [(day + 'T14:30:00Z', 6)])])
    labels = [label for _, _, label in schedule(document)]
    closes = [100, 100, 100, Decimal('100.00000002'), Decimal('100.00000001'), Decimal('100.00000002')]
    rows = [bar(key('A'), label, 100, close) for label, close in zip(labels, closes, strict=True)]
    cfg = config(directory, document, [key('A')], labels[0], labels[0], labels[-1], buy_hold('1.00000000'),
                 capital='1000000000000000000000000000.00000000')
    return cfg, document, rows


def fixture_prefix(directory):
    """BBB is observed during warm-up only; AAA costs more than the capital."""
    day = '2024-01-02'
    document = calendar([(day, [(day + 'T14:30:00Z', 6)])])
    labels = [label for _, _, label in schedule(document)]
    rows = [bar(key('AAA'), label, 30 + n, 31 + n) for n, label in enumerate(labels)]
    rows += [bar(key('BBB'), label, 20, 21) for label in labels[:2]]
    cfg = config(directory, document, [key('BBB'), key('AAA')], labels[0], labels[2], labels[-1], buy_hold('1.00000000'), policy='allow-missing')
    return cfg, document, rows


FIXTURES = dict(a=fixture_a, b=fixture_b, c=fixture_c, long=fixture_long, epoch=fixture_epoch,
                funded=fixture_funded, half=fixture_half, equal=fixture_equal,
                deferral=fixture_deferral, zero=fixture_zero, near=fixture_near, prefix=fixture_prefix)


def large(directory, series=32, releases=4096, dense=False, wide=False):
    """By default the largest accepted run, in sessions of at most 1,024 minutes."""
    start = datetime(2024, 1, 2, tzinfo=timezone.utc)
    days = [start + timedelta(days=i) for i in range((releases + 1023) // 1024)]
    document = calendar([(str(d.date()), [(stamp(d), min(1024, releases - 1024 * i))]) for i, d in enumerate(days)])
    labels = [label for _, _, label in schedule(document)]
    symbols = [f'Z{i:031}' if wide else f'INVENT{i:02}' for i in range(series)]
    top = 10**18 - 1
    rows = []
    for i, symbol in enumerate(symbols):
        for n, label in enumerate(labels):
            price = top if wide else (12 + 2 * (n % 2) if dense else 10 + abs((n + i) % 40 - 20)) * UNIT
            rows.append((*key(symbol), label, price, price, price, price, top if wide else UNIT))
    warm = labels[0] if dense else labels[min(64, releases - 1)]
    if wide:
        cfg = config(directory, document, [key(s) for s in symbols], labels[0], labels[0], labels[-1],
                     buy_hold('9999999999.99999999'), capital='1000000000000000000000000000.00000000',
                     ceiling='9999999999.99999999', fixed='100000000000000000000.00000000', rate=10_000, sessions=366)
    else:
        cfg = config(directory, document, [key(s) for s in symbols], labels[0], warm, labels[-1],
                     dual_sma(1, 2, '1.25000000') if dense else dual_sma(20, 50, '1.25000000'), capital='10000.00000000')
    return cfg, document, rows


if __name__ == '__main__':
    name, target = sys.argv[1], Path(sys.argv[2]).resolve()
    provision(target, *(large(target) if name == 'large' else FIXTURES[name](target)))
