# SPDX-License-Identifier: Apache-2.0
"""Compile the external consumer with an additional SQLite admission path."""
from pathlib import Path
from tempfile import TemporaryDirectory
import os
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'replay/tests/sqlite'))
import test_replay_sqlite as sql


def rows():
    key = ('synthetic', 'A', 'synthetic', 'raw', '1Min', 'USD', '2024-01-02')
    for d, opens, closes in [(2, [10, 10, 1, 11, 0, 10, 9], [10, 10, 10, 11, 0, 12, 13]),
                             (4, [9] * 7, [8] * 7)]:
        for i, (o, c) in enumerate(zip(opens, closes), 29):
            if o:
                yield (*key, f'2024-01-{d:02}T14:{i}:00Z',
                       *(n * 10**8 for n in (o, max(o, c), min(o, c), c, 1)))


with TemporaryDirectory() as directory:
    work = Path(directory)
    db = sql.make_db(work / 'fixture.db', rows())
    project = ROOT / 'validation/tests/external_validation_minute.gpr'
    (work / project.name).write_text('with "market_replay_sqlite.gpr";\n' + project.read_text())
    example = ROOT / 'examples/ada/example_minute_validation.adb'
    source = example.read_text()
    start = source.index('   Market.Replay.Intraday.Admit')
    end = source.index('   declare', start)
    capture = source[start:end].replace('Admit', 'SQLite.Capture').replace(
        '(Input,', '(Input, Ada.Command_Line.Argument (1),').replace(", Read'Access", '')
    program = ('with Ada.Command_Line; with Market.Replay.Intraday.SQLite;\n' + source[:start]
               + '   if Ada.Command_Line.Argument_Count = 0 then\n' + source[start:end]
               + '   else\n' + capture + '   end if;\n' + source[end:])
    (work / example.name).write_text(program.replace('if R.Result.Eligible then',
        'Put_Line (R.Selection_ID); Put_Line (R.Validation_ID); if R.Result.Eligible then'))
    env = dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr') + ':' + os.environ['GPR_PROJECT_PATH'])
    for opt in ('0', '2'):
        sub = 'v9-sqlite-O' + opt
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', work / project.name, '--subdirs=' + sub,
                        '-cargs:Ada', '-O' + opt, '-gnata', '-gnato'], env=env, check=True)
        binary = work / 'bin' / sub / example.stem
        memory, sqlite = (subprocess.check_output([binary, *args], timeout=20) for args in ([], [db]))
        if memory != sqlite or not memory.endswith((example.parent / 'expected' / (example.stem + '.txt')).read_bytes()):
            raise AssertionError((memory, sqlite))
        print(sub, memory.decode().strip())
