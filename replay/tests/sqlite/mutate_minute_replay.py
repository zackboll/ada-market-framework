# SPDX-License-Identifier: Apache-2.0
"""Compile isolated faults against a committed export, then check observable effects."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

from test_minute_replay import (Fixture, LIMITS, MINUTE, SECOND, START, calendar,
                                fixed, oracle, sql, stamp, tail_sample)

CORE = 'replay/src/market-replay-intraday.adb'
CLOCK = 'sync/planner/market-collection-intraday.adb'
DB = 'storage/sqlite/src/market-storage-sqlite.adb'
INDEX = 'Index : constant Natural := Data.Slots (Seq, Slot);'
FAULTS = {
    'early': (CLOCK, 'return Start + Duration (60 + Lag);', 'return Start + Duration (Lag);'),
    'ignored-lag': (CLOCK, 'return Start + Duration (60 + Lag);', 'return Start + 60.0;'),
    'inclusive-close': (CORE, 'and then T < Span.Close_UTC', 'and then T <= Span.Close_UTC'),
    'timeframe': (DB, 'Bind (Stmt, 5, To_String (Key.Timeframe));', 'Bind (Stmt, 5, "1Day");'),
    'asof': (DB, 'Bind (Stmt, 7, To_String (Key.Asof));', 'Bind (Stmt, 7, "2024-01-01");'),
    'dropped-empty': (CORE, 'Run.Position := Seq;', '''Run.Position := Seq;
      if Payload.Observations.Is_Empty and then Has_Next (Run) then
         Advance (Run, Result);
      end if;'''),
    'forward-fill': (CORE, INDEX, '''Index : constant Natural :=
              (if Data.Slots (Seq, Slot) = 0 and then Seq > 1 then Data.Slots (Seq - 1, Slot)
               else Data.Slots (Seq, Slot));'''),
    'page-loss': (CORE, 'exit when Seen < Limits.Page_Size', 'exit when Seen <= Limits.Page_Size'),
    'split': (CORE, 'Payload.Count := Data.Width;', '''Payload.Count := (if Payload.Observations.Last_Index > 1
        then 1 else Data.Width);'''),
    'cutoff': (CORE, 'if C.Release_At (Request.Last, Request.Lag) >', 'if Request.Last >'),
    'future': (CORE, INDEX, "Index : constant Natural := Data.Slots (Positive'Min (Seq + 1, Data.Length), Slot);"),
    'identity': (CORE, 'Field (C.Exact_Byte_Digest (Calendar));', 'Field ("");'),
    'tail-upper-bound': (CORE, 'Stop : constant Stamp :=\n'
                         '           (if Request.Last < Span.Close_UTC then Request.Last else Label_Of (UTC (Span.Close_UTC) - 1.0));',
                         'Stop : constant Stamp := Data.Clock (Last).Label;'),
    'tail-page-stop': (CORE, 'or else Last_Row = Stop;', 'or else Position > Last;'),
}


def check(f, name):
    if name in ('tail-upper-bound', 'tail-page-stop'):
        doc, req, keys, rows = tail_sample(True)
        bad = sql.row(keys[0], stamp(START + MINUTE + SECOND), 4)
        # A short page isolates clipping; exactly two valid rows fill the
        # first page and isolate stopping when scheduled slots run out.
        size = 16384 if name == 'tail-upper-bound' else 2
        f.load(doc, req, keys, rows + [bad], LIMITS[:-1] + [size])
        outcomes = [sql.probe(f.db, f.path, mode) for mode in ('memory', 'db')]
        if all(p.returncode != 0 and 'MARKET.REPLAY.INVALID_OBSERVATION' in p.stderr and not p.stdout
               for p in outcomes):
            return
        expected = oracle(doc, req, keys, rows)
        assert all(p.returncode == 0 and p.stdout.splitlines() == expected for p in outcomes), outcomes
        raise AssertionError(name)
    doc, req, keys, rows = fixed()
    if name in ('inclusive-close', 'cutoff'):
        if name == 'inclusive-close':
            doc = calendar([(START, 3), (START + 4 * MINUTE, 3)])
        else:
            req[4] = '2024-01-02T14:38:59Z'
        f.load(doc, req, keys, rows[:4])
        result = sql.probe(f.db, f.path, 'db')
        if result.returncode:
            assert 'INVALID_REQUEST' in result.stderr, result.stderr
            return
        assert result.stdout.splitlines()[1] == ('6 12 3 9' if name == 'inclusive-close' else '7 14 3 11')
        raise AssertionError(name)
    expected = oracle(doc, req, keys, rows)
    f.load(doc, req, keys, rows, [2, 1, 7, 14, 4, 1])
    got = f.run()
    # Only the named behavioral mismatch counts. An exception, crash,
    # unrelated mismatch or failed build aborts the experiment.
    if name in ('early', 'ignored-lag'):
        assert got[4].split()[4] == '2024-01-02T14:33:00Z', name
    elif name in ('timeframe', 'asof'):
        assert got[6 if name == 'timeframe' else 7].endswith('|-|-'), name
    elif name == 'dropped-empty':
        assert len(got[4:]) == 7, name
    elif name == 'forward-fill':
        assert got[6].endswith('|-|-'), name
    elif name == 'page-loss':
        assert got[8] == expected[8], name
    elif name == 'split':
        assert len(got[5].split('|')) == 3, name
    elif name == 'future':
        assert got[4].endswith('|-|-'), name
    elif name == 'identity':
        assert got[4:] == expected[4:]
        assert got[0] == expected[0], name
    else:
        raise ValueError(name)


def main():
    sys.path.insert(0, str(Path('providers/alpaca/tests').resolve()))
    from mutate_intraday import private_dependencies
    head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    print('mutation export', head, flush=True)
    with tempfile.TemporaryDirectory(prefix='minute-mutants-') as tmp:
        root = Path(tmp) / 'export'
        root.mkdir()
        with subprocess.Popen(['git', 'archive', head], stdout=subprocess.PIPE) as proc:
            with tarfile.open(fileobj=proc.stdout, mode='r|*') as archive:
                archive.extractall(root, filter='data')
            assert proc.wait() == 0
        private_dependencies(root)
        sql.PROBE = root / 'build/bin/minute_replay_probe'
        sql.INIT = root / 'build/bin/market-storage'

        def build():
            for item in ('obj', 'lib', 'bin'):
                path = root / 'build' / item
                if path.exists():
                    shutil.rmtree(path)
            subprocess.run(['make', 'JOBS=8', 'build-replay-minute'], cwd=root, check=True,
                           stdout=subprocess.DEVNULL, timeout=180)

        build()
        f = Fixture(Path(tmp))
        for name in FAULTS:
            check(f, name)
        print('clean control passed', flush=True)
        for name, (filename, old, new) in FAULTS.items():
            path = root / filename
            original = path.read_text()
            assert original.count(old) == 1, name
            path.write_text(original.replace(old, new))
            build()
            try:
                check(f, name)
            except AssertionError as exc:
                if exc.args != (name,):
                    raise
                print(name, 'compiled; named behavioral assertion failed', flush=True)
            else:
                raise AssertionError('survived: ' + name)
            path.write_text(original)
        build()
        for name in FAULTS:
            check(f, name)
        print('restored clean control passed', flush=True)


if __name__ == '__main__':
    os.umask(0o077)
    main()