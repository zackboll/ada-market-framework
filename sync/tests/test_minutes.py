# SPDX-License-Identifier: Apache-2.0
"""ALPACA-005: exact datetime/SQLite oracle and synthetic transport qualification."""
from datetime import datetime, timedelta, timezone
from decimal import Decimal
import hashlib
import json
import os
from pathlib import Path
import random
import sqlite3
import subprocess
import tempfile
import unittest
from urllib.parse import urlencode

BIN = Path('build/bin')
ENV = dict(PATH=os.defpath, TZ='America/New_York', LC_ALL='C')
BASE = datetime(2024, 1, 2, 14, 30, tzinfo=timezone.utc)
MIN = timedelta(minutes=1)
SEC = timedelta(seconds=1)
SYMBOL = 'SYNTHA'
ASOF = '2024-07-05'
INSERT = 'insert into bars values(null,"alpaca",?,"sip","raw",?,"USD",?,?,?,?,?,?,?)'


def stamp(t):
    return t.isoformat().replace('+00:00', 'Z')


def label(i):
    return stamp(BASE + MIN * i)


def row(t, symbol=SYMBOL, frame='1Min', asof=ASOF, price=1):
    return symbol, frame, asof, t, price, price, price, price, 100000000


def write(path, value):
    path.write_text(json.dumps(value, separators=(',', ':')))


def invoke(name, *args, code=0, data=''):
    p = subprocess.run([BIN / name, *args], input=data, capture_output=True, text=True, env=ENV, timeout=90)
    assert p.returncode == code, (name, p.returncode, p.stdout, p.stderr)
    return p.stdout + p.stderr


def fixture(root, spans, symbols=(SYMBOL,), **caps):
    cfg = json.loads(Path('examples/sync-minute-config.json').read_text())
    groups = {}
    for start, n in spans:
        groups.setdefault(str(start.date()), []).append(dict(open_utc=stamp(start), close_utc=stamp(start+n*MIN)))
    cfg.update(from_date=min(groups), through_date=max(groups), symbols=list(symbols),
               archive_directory=str(root/'runs'), session_calendar='cal')
    cfg['bounds'].update(dict(max_windows=10000, max_http_attempts=10000, max_planned_minutes=10000000,
                              sync_timeout_seconds=3600, max_calendar_sessions=4096, max_calendar_intervals=4096) | caps)
    cal = dict(schema_version=2, calendar_id='oracle', timezone='America/New_York',
               from_date=min(groups), through_date=max(groups),
               sessions=[dict(date=k, intervals=v) for k, v in groups.items()])
    write(root/'cal', cal)
    write(root/'config', cfg)
    return cfg, cal


def oracle(con, spans, cfg, snapshot):
    # Deliberately enumerate every authorized minute. Never use an Ada
    # timestamp, index offset, missing count or proposed split as input.
    eligible = existing = deferred = 0
    windows = []
    missing = set()
    width = cfg['bounds']['max_minutes_per_window']
    for sym in sorted(cfg['symbols']):
        have = {datetime.fromisoformat(t) for t, in con.execute(
            "select timestamp from bars where provider='alpaca' and symbol=? and feed='sip' and adjustment='raw' "
            "and timeframe='1Min' and currency='USD' and asof=?", (sym, cfg['series']['asof']))}
        for start, size in spans:
            run = []
            for i in range(size):
                t = start+i*MIN
                release = t+MIN+cfg['eligibility_delay_seconds']*SEC
                if release > snapshot:
                    deferred += 1
                    continue
                eligible += 1
                if t in have:
                    existing += 1
                    run = []
                else:
                    missing.add((sym, t))
                    if not run or len(run) == width:
                        run = []
                        windows.append(run)
                    run.append((sym, t, release))
    return (eligible, existing, len(missing), deferred, len(windows)), [
        [w[0][0], stamp(w[0][1]), stamp(w[-1][1]), str(len(w)), stamp(w[-1][2])] for w in windows], missing


def transport(first, last, rows=(), *, symbol=SYMBOL, token='', more=None, at=0, elapsed=0, status=200,
              price='0.1234e3', returned=None):
    query = dict(symbols=symbol, timeframe='1Min', start=label(first), end=label(last), feed='sip',
                 adjustment='raw', asof=ASOF, currency='USD', sort='asc', limit=1000)
    if token:
        query['page_token'] = token
    bars = [dict(t=label(i), o='PRICE', h='PRICE', l='PRICE', c='PRICE', v=1, n=1, vw='PRICE') for i in rows]
    body = json.dumps(dict(bars={returned or symbol: bars} if bars else {}, next_page_token=more))
    return f'{at}\n{elapsed}\n{urlencode(query)}\n{status}\n' + body.replace('"PRICE"', price) + '\n'


def steps(*replies):
    return str(len(replies))+'\n'+''.join(replies)


class Minutes(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = root = Path(tmp.name)
        self.db, self.path = root/'db', root/'config'
        invoke('market-storage', 'init', '--db', self.db)
        self.con = sqlite3.connect(self.db)
        self.addCleanup(self.con.close)
        self.cfg, self.cal = fixture(root, [(BASE, 10)])

    def seed(self, rows):
        with self.con:
            self.con.execute('delete from bars')
            self.con.executemany(INSERT, rows)

    def probe(self, mode='plan', now=label(9), data=''):
        return invoke('minute_probe', mode, self.db, self.path, now, data=data)

    def compare(self, spans, cfg, snapshot, reason):
        counts, expected, missing = oracle(self.con, spans, cfg, snapshot)
        output = self.probe(now=stamp(snapshot)).splitlines()
        actual = [line.split()[1:] for line in output if line.startswith('gap ')]
        measured = tuple(map(int, output[1].split()[1:6]))
        self.assertTrue(measured == counts, f'{reason}: got {measured}, expected {counts}')
        self.assertTrue(actual == expected, reason+f": got {actual[:4]}, expected {expected[:4]}")
        labels = [(sym, datetime.fromisoformat(t)+i*MIN) for sym, t, end, n, release in actual for i in range(int(n))]
        self.assertEqual(len(labels), len(set(labels)), reason)
        self.assertEqual(set(labels), missing, reason)
        return counts, actual

    def test_fixed(self):
        self.seed([row(label(i)) for i in (1, 4, 8)] + [row(label(0), frame='1Day'),
                  row(label(3), asof='2024-01-01'), row(stamp(BASE+SEC)), row(label(-1))])
        counts, gaps = self.compare([(BASE, 10)], self.cfg, BASE+9*MIN, 'fixed coverage')
        self.assertEqual(counts, (7, 2, 5, 3, 3))
        self.assertEqual([(w[1], w[2]) for w in gaps], [(label(a), label(b)) for a, b in [(0,0),(2,3),(5,6)]])

    def test_identity(self):
        self.seed([row(label(1),frame='1Day'), row(label(3),asof='2024-01-01')])
        self.compare([(BASE,10)], self.cfg, BASE+15*MIN, 'identity isolation')

    def test_splits(self):
        spans = [(BASE, 5), (BASE+7*MIN, 4), (BASE+11*MIN, 2)]
        cfg, _ = fixture(self.root, spans, max_minutes_per_window=3, max_query_rows=2)
        self.compare(spans, cfg, BASE+20*MIN, 'interval partition')

    def test_closed_end(self):
        self.compare([(BASE,10)], self.cfg, BASE+20*MIN, 'exclusive close')

    def test_generated(self):
        rng = random.Random(5005)
        for i in range(1000):
            day = datetime.fromisoformat(rng.choice(['2023-12-31', '2024-02-28', '2024-03-08',
                                                    '2024-07-03', '2024-11-01', '2024-04-30'])+'T00:00:00Z')
            spans = []
            for j in range(1+i%3):
                date = day+timedelta(days=j*(3 if day.month in (3,11) else 1))
                hour = 13 if 3 < date.month < 11 or date.month == 3 and date.day >= 10 or date.month == 11 and date.day < 3 else 14
                start = date + timedelta(hours=hour, minutes=30)
                if i%4 == 0:
                    spans.append((start-180*MIN, 35))
                spans.append((start, 390 if i%10 == 0 else 210 if i%10 == 1 else rng.randint(2, 50)))
                if i%3:
                    spans.append((date+21*60*MIN, 10))
            symbols = [SYMBOL, 'SYNTHB', 'SYNTHC'][:1+i%3]
            rng.shuffle(symbols)
            cfg, _ = fixture(self.root, spans, symbols, max_minutes_per_window=rng.choice([1,2,7,32,210,390]),
                             max_query_rows=rng.choice([1,2,8,64,512]))
            lag = cfg['eligibility_delay_seconds'] = rng.choice([0,1,59,120,900])
            write(self.path, cfg)
            a, n = rng.choice(spans)
            snapshot = a+rng.randint(1,n)*MIN+(lag-i%2)*SEC if i%5 else spans[-1][0]+timedelta(days=1)
            self.seed(row(stamp(a+k*MIN), sym) for sym in symbols for a,n in spans for k in range(n)
                      if i%4 == 1 or i%4 == 2 and k%2 or i%4 == 3 and rng.random() < .8)
            self.compare(spans, cfg, snapshot, f'case {i}')
            if i%25 == 0:
                cfg['bounds']['max_planned_minutes'] = sum(n for _,n in spans)*len(symbols)-1
                write(self.path, cfg)
                self.assertTrue(self.probe(now=stamp(snapshot)).startswith('reject '))

    def cli(self, action='plan', code=0):
        out = invoke('market-sync', action, '--db', self.db, '--config', self.path,
                     *(['--details'] if action == 'plan' else []), code=code)
        self.assertNotIn(str(self.root), out)
        return out

    def test_bounds(self):
        fixture(self.root, [(datetime.fromisoformat('2399-12-31T23:57:00Z'), 2)])
        self.assertIn('invalid_configuration', self.cli(code=1))
        fixture(self.root, [(BASE, 10)], max_minutes_per_window=5, sync_timeout_seconds=1,
                min_request_interval_milliseconds=1000)
        self.assertIn('planning_limit_exceeded', self.cli('sync', 1))
        fixture(self.root, [(BASE, 10)], max_minutes_per_window=2, max_http_attempts=4)
        self.assertIn('planning_limit_exceeded', self.cli('sync', 1))
        fixture(self.root, [(BASE, 5), (BASE+7*MIN, 2)], max_calendar_intervals=1)
        self.cli(code=1)
        fixture(self.root, [(BASE, 5), (BASE+1440*MIN, 2)], max_calendar_sessions=1)
        self.cli(code=1)
        cfg, cal = fixture(self.root, [(BASE, 10)])
        (self.root/'cal').write_text('{"schema_version":2,'+json.dumps(cal)[1:])
        self.cli(code=1)
        self.assertFalse((self.root/'runs').exists())

    def test_midnight(self):
        spans = [(datetime.fromisoformat('2024-02-29T23:55:00Z'),10)]
        cfg,_ = fixture(self.root, spans, max_query_rows=1)
        a = spans[0][0]
        self.seed(row(stamp(a+offset)) for offset in [MIN,2*MIN+SEC,5*MIN,6*MIN])
        self.compare(spans, cfg, a+12*MIN, 'midnight')

    def test_cli(self):
        before = self.db.read_bytes(), self.db.stat().st_mtime_ns
        out = self.cli()
        self.assertIn('scheduled=10\neligible=10\nexisting=0\nmissing=10\ndeferred=0\nwindows=1', out)
        self.assertIn(hashlib.sha256((self.root/'cal').read_bytes()).hexdigest(), out)
        for field in ['snapshot=', 'eligibility_delay_seconds=120', 'provider=alpaca feed=sip adjustment=raw',
                      'timeframe=1Min currency=USD asof='+ASOF, 'end='+label(9)+' minutes=10']:
            self.assertIn(field, out)
        self.assertEqual(before, (self.db.read_bytes(), self.db.stat().st_mtime_ns))
        self.seed(row(label(i)) for i in range(10))
        self.assertIn('remaining=0\ndisposition=no_work', self.cli('sync', 3))
        write(self.root/'cal', self.cal | {'sessions': []})
        self.assertIn('scheduled=0', self.cli())
        self.assertFalse((self.root/'runs').exists())

    def test_admission(self):
        cfg = self.cfg
        for fields in [dict(extra=0), dict(schema_version=1), dict(symbols=[]), dict(symbols=['A','A']),
                       dict(symbols=['x']), dict(from_date='2024-01-01'), dict(archive_directory='.'),
                       dict(eligibility_delay_seconds=-1), dict(page_limit=10**40), dict(session_calendar=''),
                       dict(through_date='2024-02-30'), dict(archive_directory='/tmp/\x00bad')]:
            write(self.path, cfg | fields)
            self.assertIn('invalid_configuration', self.cli(code=1))
        for key in cfg['series']:
            for series in [cfg['series'] | {key: '1Day'}, {k:v for k,v in cfg['series'].items() if k != key}]:
                write(self.path, cfg | dict(series=series))
                self.cli(code=1)
        for key in cfg['bounds']:
            write(self.path, cfg | dict(bounds=cfg['bounds'] | {key: 2147483648}))
            self.cli(code=1)
        for caps in [dict(max_pages=1),dict(max_bars=1),dict(max_windows=1,max_minutes_per_window=2),
                     dict(max_http_attempts=1,max_minutes_per_window=2),dict(max_planned_minutes=9)]:
            write(self.path, cfg | dict(page_limit=20, bounds=cfg['bounds'] | caps))
            out = self.cli('sync', 1)
            self.assertRegex(out, 'invalid_configuration|planning_limit_exceeded')
        self.path.write_text('{"page_limit":1000,'+json.dumps(cfg)[1:])
        self.cli(code=1)
        write(self.path, cfg)
        session = self.cal['sessions'][0]
        span = session['intervals'][0]
        for spans in [[], [span,span], [span | dict(close_utc=label(0))], [span | dict(open_utc=label(11))],
                      [span | dict(open_utc=stamp(BASE+SEC))], [span | dict(open_utc=label(-1440))],
                      [span | dict(other=1)], [span,dict(open_utc=label(9),close_utc=label(12))]]:
            write(self.root/'cal', self.cal | dict(sessions=[session | dict(intervals=spans)]))
            self.cli(code=1)
        for fields in [dict(schema_version=1),dict(sessions=[session,session]),dict(timezone=''),dict(extra='')]:
            write(self.root/'cal', self.cal | fields)
            self.cli(code=1)
        self.assertFalse((self.root/'runs').exists())

    def check(self, want, *replies, mode='sync', now=label(12), why='sync outcome'):
        result = self.probe(mode, now, steps(*replies))
        self.assertIn('result '+want+' '+str(len(replies))+'\n', result, why+' '+result)

    def test_sparse(self):
        self.check('INCOMPLETE NONE 1 1 0 2 2 8 TRUE', transport(0,9,[1],more='a/b'),
                   transport(0,9,[7],token='a/b',at=.5))
        self.check('INCOMPLETE NONE 3 0 3 3 0 8 TRUE', transport(0,0), transport(2,6,at=.5),
                   transport(8,9,at=1), why='empty remains unresolved')
        self.check('COMPLETE NONE 3 3 0 4 8 0 TRUE', transport(0,0,status=429), transport(0,0,[0],at=1),
                   transport(2,6,range(2,7),at=1.5), transport(8,9,[8,9],at=2))
        self.check('NO_WORK NONE 0 0 0 0 0 0 TRUE')
        self.assertEqual(self.con.execute('select distinct close from bars').fetchall(),
                         [(int(Decimal('0.1234e3')*10**8),)])
        self.assertEqual(self.con.execute('select count(*) from datasets').fetchone(), (4,))
        self.assertEqual(len(list((self.root/'runs').glob('run-*'))), 7)

    def test_order(self):
        fixture(self.root, [(BASE,10)], ['SYNTHB', SYMBOL])
        self.check('COMPLETE NONE 2 2 0 2 20 0 TRUE', transport(0,9,range(10)),
                   transport(0,9,range(10),symbol='SYNTHB',at=.5))

    def test_eligibility(self):
        for instant in [BASE+3*MIN-SEC, BASE+3*MIN, BASE+11*MIN+59*SEC]:
            self.compare([(BASE, 10)], self.cfg, instant, 'eligibility boundary')
        # The call started at :59, advancing beyond a release must not grow it.
        self.check('COMPLETE NONE 1 1 0 1 1 0 TRUE', transport(0,0,[0],elapsed=2),
                   now=stamp(BASE+4*MIN-SEC))

    def test_outside(self):
        self.check('FAILED COLLECTION_FAILED 0 0 0 1 0 10 TRUE', transport(0,9,[0,10]), why='outside window')
        self.assertFalse(list((self.root/'runs').glob('run-*')))

    def test_publish(self):
        # Occupy the final destination after staging, before atomic rename.
        with subprocess.Popen([BIN/'minute_probe','pause',self.db,self.path,label(12)], env=ENV,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
            p.stdin.write(steps(transport(0,9,[0])))
            p.stdin.flush()
            self.assertEqual(p.stdout.readline(), 'transport\n')
            stage, = (self.root/'runs').glob('.incomplete-*')
            occupied = stage.with_name('run-'+stage.name[-6:])
            occupied.mkdir()
            out, _ = p.communicate('\n', timeout=15)
            self.assertIn('FAILED COLLECTION_FAILED 0 0 0 1 0 10 TRUE 1', out)
            self.assertEqual(list(occupied.iterdir()), [])
            self.assertEqual(self.con.execute('select count(*) from bars').fetchone(), (0,))

    def test_invalid(self):
        for kwargs in [dict(rows=[1,1]), dict(rows=[2,1]), dict(rows=[0],price='1e-9'),
                       dict(rows=[1],returned='SYNTHB'), dict(rows=[0,10])]:
            self.check('FAILED COLLECTION_FAILED 0 0 0 1 0 10 TRUE', transport(0,9,**kwargs), why='reject provider rows')
        self.check('FAILED COLLECTION_FAILED 0 0 0 2 0 10 TRUE', transport(0,9,more='x'),
                   transport(0,9,more='x',token='x',at=.5))
        self.assertEqual(self.con.execute('select count(*) from bars').fetchone(), (0,))
        self.assertFalse(list((self.root/'runs').glob('run-*')))

    def test_budget(self):
        fixture(self.root, [(BASE,10)], max_minutes_per_window=5, max_http_attempts=2)
        self.check('FAILED BUDGET_EXHAUSTED 1 1 0 2 5 5 TRUE', transport(0,4,status=500),
                   transport(0,4,range(5),at=1), why='global attempts')
        self.check('COMPLETE NONE 1 1 0 1 5 0 TRUE', transport(5,9,range(5,10)))

    def test_deadline(self):
        fixture(self.root, [(BASE,10)], sync_timeout_seconds=1)
        self.probe('expire')
        self.check('FAILED BUDGET_EXHAUSTED 0 0 0 1 0 10 TRUE', transport(0,9,[0],elapsed=1))
        self.check('FAILED COLLECTION_FAILED 0 0 0 0 0 10 TRUE', mode='rewind', why='delay at start')

    def test_recheck(self):
        self.check('FAILED STORAGE_FAILURE 1 0 0 1 0 10 FALSE', transport(0,9,[0]), mode='close', why='unknown coverage')

    def test_recover(self):
        self.check('FAILED STORAGE_FAILURE 1 0 0 1 0 10 TRUE', transport(0,9,range(10)), mode='readonly')
        run, = (self.root/'runs').glob('run-*')
        for _ in range(2):
            invoke('market-storage','import','--db',self.db,'--dataset',run)
        self.check('NO_WORK NONE 0 0 0 0 0 0 TRUE')
        self.assertEqual(self.con.execute('select count(*) from dataset_bars').fetchone(), (10,))

    def test_identical_late_row(self):
        with subprocess.Popen([BIN/'minute_probe','pause',self.db,self.path,label(12)], env=ENV,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
            p.stdin.write(steps(transport(0,9,[0,9])))
            p.stdin.flush()
            self.assertEqual(p.stdout.readline(), 'transport\n')
            self.seed([row(label(9),price=12340000000)])
            out, _ = p.communicate('\n', timeout=15)
            self.assertIn('INCOMPLETE NONE 1 1 0 1 1 8 TRUE 1', out)
            self.assertEqual(self.con.execute('select count(*) from dataset_bars').fetchone(), (2,))

    def test_busy_conflict(self):
        self.con.execute('begin immediate')
        self.check('FAILED STORAGE_FAILURE 1 0 0 1 0 10 TRUE', transport(0,9,[0]))
        self.con.rollback()
        with subprocess.Popen([BIN/'minute_probe','pause',self.db,self.path,label(12)], env=ENV,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
            p.stdin.write(steps(transport(0,9,[0,9])))
            p.stdin.flush()
            self.assertEqual(p.stdout.readline(), 'transport\n')
            self.seed([row(label(9))])
            before = list(self.con.iterdump())
            out, _ = p.communicate('\n', timeout=15)
            self.assertIn('FAILED IMPORT_CONFLICT 1 0 0 1 0 9 TRUE 1', out)
            self.assertEqual(list(self.con.iterdump()), before)


if __name__ == '__main__':
    unittest.main()
