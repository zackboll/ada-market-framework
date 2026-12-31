# SPDX-License-Identifier: Apache-2.0
"""Compile the VALIDATION-016 external consumer with an additional SQLite admission path.

The identity and output must match the in-memory run at O0 and O2.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
import os
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'replay/tests/sqlite'))
import test_replay_sqlite as sql  # noqa: E402


def rows():
    key = ('synthetic', 'A', 'synthetic', 'raw', '1Min', 'USD', '2024-01-01')
    for d in range(1, 4):
        for i in range(30, 35):
            opening = (11 if d == 3 else 10) * 10**8
            close = opening if i != 34 else opening * 11 // 10
            yield (*key, f'2024-01-{d:02}T14:{i}:00Z', opening, close, opening, close, 10**8)


with TemporaryDirectory() as directory:
    work = Path(directory)
    db = sql.make_db(work / 'fixture.db', rows())
    project = ROOT / 'validation/tests/external_minute_regimes.gpr'
    (work / project.name).write_text('with "market_replay_sqlite.gpr";\n' + project.read_text())
    example = ROOT / 'examples/ada/example_minute_regimes.adb'
    source = example.read_text()
    start = source.index('         M.Admit')
    end = source.index('      end return;', start)
    capture = source[start:end].replace('Admit', 'SQLite.Capture').replace(
        '(Input,', '(Input, Ada.Command_Line.Argument (1),').replace(", Read'Access", '')
    program = ('with Ada.Command_Line; with Market.Replay.Intraday.SQLite;\n' + source[:start]
               + '   if Ada.Command_Line.Argument_Count = 0 then\n' + source[start:end]
               + '   else\n' + capture + '   end if;\n' + source[end:])
    marker = '   for Row of Result.Periods loop'
    assert program.count(marker) == 1
    (work / example.name).write_text(program.replace(marker, '   Put_Line (Standard_Error, Result.ID);\n' + marker))
    env = dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr') + ':' + os.environ.get('GPR_PROJECT_PATH', ''))
    for opt in ('0', '2'):
        sub = 'v16-sqlite-O' + opt
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', work / project.name, '--subdirs=' + sub,
                        '-cargs:Ada', '-O' + opt, '-gnata', '-gnato'], env=env, check=True)
        binary = work / 'bin' / sub / example.stem
        memory, sqlite = (subprocess.run([binary, *args], capture_output=True, check=True, timeout=60)
                          for args in ([], [db]))
        assert memory.stdout == sqlite.stdout == (example.parent / 'expected' / (example.stem + '.txt')).read_bytes()
        assert memory.stderr == sqlite.stderr and len(memory.stderr.strip()) == 64
        print(sub, 'matched memory and SQLite', memory.stderr.decode().strip())
