# SPDX-License-Identifier: Apache-2.0
"""Run inside alr exec; exercise only compiled behavioral changes to a committed export."""
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile

sys.path.insert(0, str(Path('providers/alpaca/tests').resolve()))
from mutate_intraday import build, private_dependencies, test

P = 'sync/planner/market-collection-intraday.adb'
S = 'sync/alpaca/alpaca-sync.adb'
DB = 'storage/sqlite/src/market-storage-sqlite.adb'
C = 'providers/alpaca/src/alpaca-collector.adb'
PROJECT = 'sync/tests/sync_tests.gpr'
FAULTS = [
    ('forming', 'eligibility', 'eligibility boundary', P, 'Snapshot - (Start + Duration (Lag))) / 60',
     'Snapshot - (Start + Duration (Lag))) / 60 + 1'),
    ('ignore-delay', 'eligibility', 'eligibility boundary', P, 'Snapshot - (Start + Duration (Lag))', 'Snapshot - Start'),
    ('exclusive-close', 'closed_end', 'exclusive close', P, 'Integer (Stop - Start) / 60;', 'Integer (Stop - Start) / 60 + 1;'),
    ('daily', 'identity', 'identity isolation', DB, 'Bind (Stmt, 5, To_String (Key.Timeframe));', 'Bind (Stmt, 5, "1Day");'),
    ('mapping', 'identity', 'identity isolation', DB, 'Bind (Stmt, 7, To_String (Key.Asof));', 'Bind (Stmt, 7, "2024-01-01");'),
    ('bridge-break', 'splits', 'interval partition', P, '''Finish : constant Time := Start + Duration ((First + Size) * 60);''',
     '''Finish : constant Time := Start + Duration ((First + Size) * 60) +
                    (if First + Size = Length then 180.0 else 0.0);'''),
    ('bridge-existing', 'fixed', 'fixed coverage', P, 'Missing (Cursor, Index - Cursor);', 'Missing (Cursor, Index - Cursor + 1);'),
    ('split', 'splits', 'interval partition', P, "Natural'Min (Limits.Minutes_Per_Window,", "Natural'Min (Limits.Minutes_Per_Window + 1,"),
    ('empty', 'sparse', 'empty remains unresolved', S, '               Recheck;',
     '''               if Report.Empty_Archives > 0 then
                  Report.Remaining := 0;
               else
                  Recheck;
               end if;'''),
    ('outside', 'outside', 'outside window', 'providers/alpaca/src/alpaca-pages.adb',
     'Stamp <= Requests.End_At (Config), "bar timestamp outside request window"',
     'True, "bar timestamp outside request window"'),
    ('attempt-reset', 'budget', 'global attempts', C, '      if Budget /= null and then Budget.Used >= Budget.Limit then',
     '''      if Budget /= null then Budget.Used := 0; end if;
      if Budget /= null and then Budget.Used >= Budget.Limit then'''),
    ('failed-recheck', 'recheck', 'unknown coverage', S, 'Report.Remaining_Known := False;\n                  raise;',
     'Report.Remaining_Known := True; Report.Remaining := 0;\n                  raise;'),
    ('start-floor', 'deadline', 'delay at start', C, 'Require (Started >= Not_Before,', 'Require (True,'),
]


def main():
    head = subprocess.check_output(['git','rev-parse','HEAD'], text=True).strip()
    with tempfile.TemporaryDirectory(prefix='amf-minute-', dir='/tmp') as tmp:
        root = Path(tmp)
        with subprocess.Popen(['git','archive',head], stdout=subprocess.PIPE) as proc:
            with tarfile.open(fileobj=proc.stdout, mode='r|*') as archive:
                archive.extractall(root, filter='data')
            assert proc.wait() == 0
        private_dependencies(root)
        # Rebuild the storage CLI too: no links into a previous build survive.
        def rebuild(fresh):
            build(root, PROJECT, fresh=fresh)
            build(root, 'gpr/market_storage_cli.gpr')
        args = ['sync/tests/test_minutes.py']
        controls = sorted({'Minutes.test_'+f[1] for f in FAULTS})
        rebuild(False)
        clean = test(root, args+controls)
        assert clean.returncode == 0, clean.stdout
        print('clean controls passed',head,flush=True)
        for name, method, marker, file, original, modified in FAULTS:
            path = root/file
            text = path.read_text()
            assert text.count(original)==1, name
            path.write_text(text.replace(original, modified))
            try:
                rebuild(True)
                result = test(root, args+['Minutes.test_'+method])
                assert result.returncode == 1 and 'FAILED (failures=1)' in result.stdout and any(
                    line.startswith('AssertionError:') and marker in line for line in result.stdout.splitlines()
                ), (name,result.stdout)
                print(name,'compiled and killed:',marker,flush=True)
            finally:
                path.write_text(text)
        rebuild(True)
        restored = test(root, args+controls)
        assert restored.returncode == 0, restored.stdout
        print('clean restoration passed')


if __name__=='__main__':
    main()
