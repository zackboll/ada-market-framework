# SPDX-License-Identifier: Apache-2.0
"""Compile the VALIDATION-012 external consumer with an additional SQLite admission path."""
from pathlib import Path
from tempfile import TemporaryDirectory
import os
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'replay/tests/sqlite'))
import test_replay_sqlite as sql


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
    project = ROOT / 'validation/tests/external_minute_continuous_sensitivity.gpr'
    (work / project.name).write_text('with "market_replay_sqlite.gpr";\n' + project.read_text())
    example = ROOT / 'examples/ada/example_minute_continuous_sensitivity.adb'
    source = example.read_text()
    start = source.index('         M.Admit')
    end = source.index('      end return;', start)
    capture = source[start:end].replace('Admit', 'SQLite.Capture').replace(
        '(Input,', '(Input, Ada.Command_Line.Argument (1),').replace(", Read'Access", '')
    program = ('with Ada.Command_Line; with Market.Replay.Intraday.SQLite;\n' + source[:start]
               + '   if Ada.Command_Line.Argument_Count = 0 then\n' + source[start:end]
               + '   else\n' + capture + '   end if;\n' + source[end:])
    (work / example.name).write_text(program.replace('   for I in 1 .. Cost.Count (E) loop',
        '   Put_Line (Standard_Error, Cost.Identity (E)); Put_Line (Standard_Error, Cost.Schedule_ID (E));\n'
        '   for I in 1 .. Cost.Count (E) loop'))
    env = dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr') + ':' + os.environ['GPR_PROJECT_PATH'])
    for opt in ('0', '2'):
        sub = 'v12-sqlite-O' + opt
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', work / project.name, '--subdirs=' + sub,
                        '-cargs:Ada', '-O' + opt, '-gnata', '-gnato'], env=env, check=True)
        binary = work / 'bin' / sub / example.stem
        memory, sqlite = (subprocess.run([binary, *args], capture_output=True, check=True, timeout=20)
                          for args in ([], [db]))
        assert memory.stdout == sqlite.stdout == (example.parent / 'expected' / (example.stem + '.txt')).read_bytes()
        assert memory.stderr == sqlite.stderr and len(memory.stderr.splitlines()) == 2
        print(sub, memory.stderr.decode().strip())
