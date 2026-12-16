# SPDX-License-Identifier: Apache-2.0
"""Exercise the real runner without using any operator paths or data."""
import argparse
from copy import deepcopy
from datetime import date, timedelta
from decimal import Decimal as D, getcontext
from hashlib import sha256
import json
import math
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time
from contextlib import closing

from research_oracle import KEY_FIELDS, Q, decisions, exact, simulate

ROOT = Path(__file__).resolve().parents[3]
EXE = ROOT / 'build/bin/market-backtest'
INIT = ROOT / 'build/bin/market-storage'
AUDIT = ROOT / 'build/obj/backtest_cli/no_network.so'
STRATEGIES = dict(cash={}, buy_hold=dict(target_shares='1.25000000'),
                  dual_sma=dict(fast_period=2, slow_period=4, target_shares='1.25000000'),
                  rsi=dict(period=2, entry_threshold=30, exit_threshold=70, target_shares='1.25000000'))


def write_private(path, value):
    path.write_text(value if isinstance(value, str) else json.dumps(value), encoding='ascii')
    path.chmod(0o600)
    return path


def key(i):
    return ('synthetic', f'INVENT{i:02}', 'synthetic', 'raw', '1Day', 'USD', '2000-01-01')


def make_db(path, rows):
    subprocess.run([INIT, 'init', '--db', path], check=True, capture_output=True, timeout=10)
    with closing(sqlite3.connect(path)) as conn, conn:
        conn.executemany('INSERT INTO bars(provider,symbol,feed,adjustment,timeframe,currency,asof,timestamp,'
                         'open,high,low,close,volume) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)', rows)
    return path


def schema(db):
    with closing(sqlite3.connect(db.as_uri() + '?mode=ro', uri=True)) as conn:
        return conn.execute('SELECT * FROM sqlite_schema ORDER BY name').fetchall()


def run(args, **kwargs):
    env = dict(os.environ, LD_PRELOAD=str(AUDIT))
    return subprocess.run([EXE, *args], env=env, capture_output=True, timeout=40, **kwargs)


def fixture(root, count=3, sessions=50, incomplete=False, warm=4):
    days = [(date(2000, 1, 3) + timedelta(days=n + 2 * (n // 5))).isoformat() for n in range(sessions)]
    calendar = dict(schema_version=1, calendar_id='invented-research-test-v1', timezone='UTC',
                    from_date=days[0], through_date=days[-1],
                    sessions=[dict(date=day, label_utc=day+'T05:00:00Z', eligible_utc=day+'T21:10:00Z') for day in days])
    cal = write_private(root / 'calendar.json', calendar)
    rows = []
    for i in range(count):
        for n, session in enumerate(calendar['sessions']):
            if incomplete and (n in (3, 9) or (i + n) % 7 == 3):
                continue
            # Rise/fall with reversals, constant, or oscillate. Fractional grid plus opening gaps.
            triangle = n % 22 if n % 22 < 12 else 22 - n % 22
            levels = (8 + triangle, 26 - triangle, 11, 8 + ((n * 13 + i) % 7))
            close = levels[i % 4] * 100_000_000 + 12_345_679
            op = close + (-7 if n % 5 == 1 else 4 if n % 5 == 2 else 0) * 100_000_000
            rows.append((*key(i), session['label_utc'], op, max(op, close), min(op, close), close, 1))
    cfg = dict(schema_version=1, database=str(root / 'invented.db'), calendar=str(cal),
               series=[dict(zip(KEY_FIELDS, key(i))) for i in reversed(range(count))],
               replay_start=days[0], evaluation_start=days[warm], replay_end=days[-1],
               availability_cutoff=days[-1]+'T23:59:59Z', missing_policy='allow-missing' if incomplete else 'complete',
               openings=[dict(date=d, opens_at=d+'T14:30:00Z') for d in days],
               starting_capital='32.00000000', maximum_target_quantity='2.00000000', fixed_commission='0.33000000',
               commission_bps=37, slippage_bps=23, periods_per_year=252)
    return cfg, calendar, rows


def set_kind(cfg, kind, params=None):
    cfg['strategy'] = dict(type=kind, parameters=STRATEGIES[kind] if params is None else params)


def qualify(path, cfg, calendar, rows, *, paced=False):
    write_private(path, cfg)
    args = ['--config', path]
    trace, expected, releases = simulate(cfg, calendar, Path(cfg['calendar']).read_bytes(), rows)
    report = run([*args, '--json'])
    assert report.returncode == 0 and not report.stderr, report.stderr
    if paced:
        with subprocess.Popen([EXE, *args, '--trace'], env=dict(os.environ, LD_PRELOAD=str(AUDIT)),
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
            chunks = []
            while chunk := child.stdout.read(1024):
                chunks.append(chunk)
                time.sleep(0.0005)
            assert child.wait(timeout=10) == 0 and not child.stderr.read()
            observed_trace = b''.join(chunks)
    else:
        proc = run([*args, '--trace'])
        assert proc.returncode == 0 and not proc.stderr, proc.stderr
        observed_trace = proc.stdout
    assert observed_trace.endswith(b'\n')
    observed_trace = observed_trace[:-1]
    if trace != observed_trace:
        idx = next((i for i, (a, b) in enumerate(zip(trace, observed_trace)) if a != b), min(len(trace), len(observed_trace)))
        raise AssertionError((cfg['strategy'], idx, trace[idx:idx+100], observed_trace[idx:idx+100]))
    actual = json.loads(report.stdout)
    for metric, value in expected['performance'].items():
        got = actual['performance'][metric]
        if isinstance(value, float):
            assert isinstance(got, (int, float)) and math.isclose(got, value, abs_tol=2e-12, rel_tol=2e-12), (metric, got, value)
            actual['performance'][metric] = value
    assert actual == expected, (actual, expected)
    return actual, releases


def hand_cases(root):
    cfg, cal, rows = fixture(root, 1, 6, warm=2)
    opens = [12, 11, 10, 50, 8, 16]
    closes = [12, 11, 10, 9, 10, 14]
    rows = [(*r[:8], int(op / Q), int(max(op, cl) / Q), int(min(op, cl) / Q), int(cl / Q), 1)
            for r, op, cl in zip(rows, opens, closes, strict=True)]
    make_db(Path(cfg['database']), rows)
    path = root / 'case.json'
    cfg.update(fixed_commission='0.00000000', commission_bps=0, slippage_bps=0)
    set_kind(cfg, 'buy_hold')
    report, _ = qualify(path, cfg, cal, rows)
    assert report['portfolio']['final_cash'] == '22.00000000'
    assert report['portfolio']['final_equity'] == '39.50000000'
    assert report['execution']['cash_deferrals'] == report['execution']['buy_fills'] == 1
    assert report['positions'][0]['desired']['origin_sequence'] == 3
    # Period one reaches exact 0 on a loss, 50 on a flat bar, 100 on a gain.
    set_kind(cfg, 'rsi', dict(period=1, entry_threshold=0, exit_threshold=100, target_shares='1.25000000'))
    report, _ = qualify(path, cfg, cal, rows)
    assert report['execution']['buy_fills'] == report['execution']['sell_fills'] == 1
    assert report['portfolio']['final_equity'] == '42.00000000'
    # Interior RSI during evaluation cannot resurrect a warm-up entry.
    p = dict(period=1, entry_threshold=30, exit_threshold=70, target_shares='1.25000000')
    assert list(decisions('rsi', p, list(map(D, (9, 8, 8, 7, 7, 9))),
                          (False, False, True, True, True, True))) == [None, None, None, D('1.25'), None, 0]
    flat_closes = [9, 8, 8, 7, 7, 9]
    alternate = [(*r[:8], op * 10**8, max(op, cl) * 10**8, min(op, cl) * 10**8, cl * 10**8, 1)
                 for r, cl, op in zip(rows, flat_closes, (9, 8, 8, 7, 50, 9), strict=True)]
    altered_db = make_db(root / 'flat-midpoint.db', alternate)
    set_kind(cfg, 'rsi', p)
    flat_report, _ = qualify(path, dict(cfg, database=str(altered_db)), cal, alternate)
    assert flat_report['execution']['accepted_intentions'] == 2
    assert flat_report['execution']['buy_fills'] == 1 and flat_report['execution']['sell_fills'] == 0
    assert flat_report['execution']['cash_deferrals'] == 1
    assert flat_report['positions'][0]['unresolved']['origin_sequence'] == 6
    set_kind(cfg, 'rsi', dict(period=20, entry_threshold=30, exit_threshold=70, target_shares='1.25000000'))
    assert qualify(path, cfg, cal, rows)[0]['execution']['accepted_intentions'] == 0
    # No scoped releases: no fabricated daily observation, CAGR or volatility.
    day = '2000-01-09'
    set_kind(cfg, 'cash')
    empty = dict(cfg, replay_start=day, evaluation_start=day, replay_end=day, openings=[],
                 availability_cutoff=day+'T23:59:59Z')
    empty_report, _ = qualify(path, empty, cal, rows)
    assert empty_report['performance']['evaluation_valuations'] == 0
    assert empty_report['performance']['annualized_volatility'] is None


def invalid_cases(root, cfg):
    set_kind(cfg, 'cash')
    path = root / 'secret-canary.json'

    def fail(doc, code='invalid_research_configuration'):
        write_private(path, doc)
        result = run(['--config', path, '--json'])
        assert result.returncode not in (0, 97) and not result.stdout, result
        assert code.encode() in result.stderr and b'secret-canary' not in result.stderr and str(root).encode() not in result.stderr, result.stderr

    fail(json.dumps(cfg).replace('"schema_version": 1', '"schema_version": 1, "schema_version": 1'))
    fail(json.dumps(cfg).replace('"provider": "synthetic"', '"provider": "synthetic", "\\u0070rovider": "synthetic"'))
    fail(' ' * (512 * 1024 + 1))
    for field, value in (('schema_version', 2), ('replay_start', '2000-02-30'), ('maximum_target_quantity', '02.00000000'),
                         ('starting_capital', 32), ('slippage_bps', 10000), ('periods_per_year', 0),
                         ('missing_policy', 'default'), ('secret-canary', 'hidden'), ('database', 'relative.db')):
        fail(dict(cfg, **{field: value}))
    fail(dict(cfg, openings=cfg['openings'][:-1]), 'opening_schedule_count')
    fail(dict(cfg, openings=list(reversed(cfg['openings']))), 'opening_session_mismatch')
    fail(dict(cfg, series=[cfg['series'][0], dict(cfg['series'][0], asof='2000-01-02')]))
    fail(dict(cfg, series=[dict(cfg['series'][0], timeframe='1Min'), *cfg['series'][1:]]))
    fail(dict(cfg, availability_cutoff=cfg['replay_start']+'T00:00:00Z'), 'releases_after_cutoff')
    for kind, params in [('cash', {'secret-canary': 2}), ('mystery', {}),
                         ('dual_sma', dict(STRATEGIES['dual_sma'], fast_period=4)),
                         ('buy_hold', dict(target_shares='3.00000000')),
                         ('rsi', dict(STRATEGIES['rsi'], entry_threshold=70))]:
        fail(dict(cfg, strategy=dict(type=kind, parameters=params)))
    write_private(path, cfg).chmod(0o644)
    unsafe = run(['--config', path])
    assert unsafe.returncode == 1 and not unsafe.stdout and unsafe.stderr == b'market-backtest: invalid_research_configuration\n'
    path.chmod(0o600)
    alias = root / 'alias.json'
    alias.symlink_to(path)
    unsafe = run(['--config', alias])
    assert unsafe.returncode == 1 and not unsafe.stdout and b'invalid_research_configuration' in unsafe.stderr
    calendar = Path(cfg['calendar'])
    calendar.chmod(0o644)
    unsafe = run(['--config', path])
    assert unsafe.returncode == 1 and not unsafe.stdout and b'invalid_private_calendar' in unsafe.stderr
    calendar.chmod(0o600)


def suite(root, demo=False):
    cfg, cal, rows = fixture(root, count=4, sessions=64)
    label = cal['sessions'][0]['label_utc']
    a = key(0)
    distractors = [('alpaca', a[1], 'iex', *a[3:]), ('alpaca', a[1], 'sip', *a[3:]),
                   (*a[:3], 'split', *a[4:]), (*a[:4], '1Min', *a[5:]), (*a[:5], 'CAD', a[6]),
                   (*a[:6], '2000-01-02'), (a[0], 'DISTRACTOR', *a[2:])]
    rows += [(*k, label, 3, 3, 3, 3, 1) for k in distractors]
    original = make_db(Path(cfg['database']), rows)
    other = make_db(root / 'reversed.db', reversed(rows))
    copy = Path(shutil.copy2(original, root / 'copy.db'))
    databases = (original, other, copy)
    fingerprints = {db: (sha256(db.read_bytes()).digest(), schema(db)) for db in databases}
    assert not any('curl' in line or 'ssl' in line for line in subprocess.check_output(['ldd', EXE], text=True).splitlines())
    linked = subprocess.check_output(['nm', EXE], text=True)
    assert not any(name in linked for name in ('alpaca__', 'market__data_access', 'sparrow__http', 'gnat__sockets'))
    path = root / 'study.json'
    if demo:
        print('Strategy  Final cash (USD)  Final equity (USD)  Buy fills  Sell fills  Cash deferrals')
    for kind in STRATEGIES:
        set_kind(cfg, kind)
        report, _ = qualify(path, cfg, cal, rows)
        if kind == 'cash':
            assert report['portfolio']['final_equity'] == cfg['starting_capital']
            assert report['performance']['total_return'] == report['performance']['maximum_drawdown'] == 0
            assert report['performance']['annualized_volatility'] == 0 and report['performance']['sharpe'] is None
            assert not any(report['execution'].values())
        if demo:
            print(kind, report['portfolio']['final_cash'], report['portfolio']['final_equity'],
                  report['execution']['buy_fills'], report['execution']['sell_fills'], report['execution']['cash_deferrals'])
            continue
        for db, paced in ((other, False), (copy, True)):
            reordered = dict(reversed(list(dict(cfg, database=str(db), series=cfg['series'][::-1]).items())))
            assert qualify(path, reordered, cal, rows, paced=paced)[0] == report
    assert all((sha256(db.read_bytes()).digest(), schema(db)) == fingerprints[db] for db in databases)
    assert not list(root.glob('*.db-*'))
    if demo:
        return
    invalid_cases(root, cfg)
    with tempfile.TemporaryDirectory(dir=root) as sub:
        hand_cases(Path(sub))
    with tempfile.TemporaryDirectory(dir=root) as sub:
        r = Path(sub)
        cfg, cal, rows = fixture(r, 4, 140, incomplete=True, warm=52)
        make_db(Path(cfg['database']), rows)
        for kind in STRATEGIES:
            set_kind(cfg, kind, dict(fast_period=20, slow_period=50, target_shares='1.25000000') if kind == 'dual_sma'
                     else dict(period=14, entry_threshold=30, exit_threshold=70, target_shares='1.25000000') if kind == 'rsi' else None)
            _, before = qualify(path, cfg, cal, rows)
            last = rows[-1]
            future = [*rows[:-1], (*last[:8], 19 * 10**8, 19 * 10**8, 19 * 10**8, 19 * 10**8, 1)]
            changed = r / 'future.db'
            if not changed.exists():
                make_db(changed, future)
            _, after = qualify(path, dict(cfg, database=str(changed)), cal, future)
            assert before[:-1] == after[:-1]
        write_private(path, dict(cfg, missing_policy='complete'))
        rejected = run(['--config', path, '--json'])
        assert rejected.returncode == 1 and not rejected.stdout and b'incomplete_replay_coverage' in rejected.stderr
    # A late invalid execution price fails after admission, without a report or trace prefix.
    set_kind(cfg, 'buy_hold')
    with tempfile.TemporaryDirectory(dir=root) as sub:
        r = Path(sub)
        cfg, cal, rows = fixture(r, 1, 4, warm=0)
        set_kind(cfg, 'buy_hold')
        upper = 10**18 - 1
        rows[1] = (*rows[1][:8], upper, upper, upper, upper, 1)
        make_db(Path(cfg['database']), rows)
        for mode in ('--json', '--trace'):
            failed = run(['--config', write_private(path, cfg), mode])
            assert failed.returncode == 1 and not failed.stdout and b'invalid_simulated_execution_price' in failed.stderr
    demo_report = run(['--demo', '--json'])
    demo_trace = run(['--demo', '--trace'])
    assert demo_report.returncode == demo_trace.returncode == 0
    assert json.loads(demo_report.stdout)['run']['financial_trace_sha256'] == sha256(demo_trace.stdout.removesuffix(b'\n')).hexdigest()
    assert run(['--help']).returncode == 0
    print('research qualification: four independent strategy/financial oracles, exact traces, reports, privacy and read-only SQLite')


def external(root):
    cfg, _, rows = fixture(root, 1, 4, warm=1)
    db = make_db(Path(cfg['database']), rows)
    app = root / 'consumer'
    app.mkdir(mode=0o700)
    for name in ('external_research.adb', 'external_research.gpr'):
        shutil.copyfile(Path(__file__).with_name(name), app / name)
    manifest = ('name = "external_research"\nversion = "0.1.0-dev"\n'
                'description = "Invented external Ada research consumer"\nlicenses = "Apache-2.0"\n'
                'project-files = ["external_research.gpr"]\nexecutables = ["external_research"]\n'
                '[[depends-on]]\nmarket_framework = "*"\ngnat_native = "=14.2.1"\n'
                '[[pins]]\nmarket_framework = { '
                f'path = {json.dumps(str(ROOT))}'
                ' }\n')
    (app / 'alire.toml').write_text(manifest, encoding='ascii')
    # Resolve the separate crate via Alire. The GPR names only exported projects.
    env = {k: v for k, v in os.environ.items()
           if k not in ('ALIRE', 'GPR_PROJECT_PATH') and not k.endswith('_ALIRE_PREFIX')}
    subprocess.run(['alr', '-n', '-C', app, 'toolchain', '--select', '--local',
                    'gnat_native=14.2.1', 'gprbuild=25.0.1'], check=True, env=env, timeout=120)
    subprocess.run(['alr', '-n', '-C', app, 'build', '--', '-j4', '--subdirs=external-research'],
                   check=True, env=env, timeout=120)
    output = subprocess.check_output([app / 'bin/external-research/external_research', db, cfg['calendar']], timeout=10,
                                     env=dict(env, LD_PRELOAD=str(AUDIT)))
    assert output == b'synthetic final equity: 28.25000000\n', output
    print('external Ada consumer: isolated Alire path pin, named public GPR imports, synthetic SQLite result')


if __name__ == '__main__':
    getcontext().prec = 60
    parser = argparse.ArgumentParser()
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--demo', action='store_true')
    modes.add_argument('--external', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='invented-research-') as temp:
        if args.external:
            external(Path(temp))
        else:
            suite(Path(temp), args.demo)
