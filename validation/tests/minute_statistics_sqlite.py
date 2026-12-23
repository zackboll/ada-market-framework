# SPDX-License-Identifier: Apache-2.0
"""Compile the VALIDATION-014 external consumer with an additional SQLite admission path.

Both the active and the passive replays are admitted from SQLite in the
second run; the output and the three experiment identities (which bind the
sources, their parents and the sampled indexes) must equal the in-memory run
byte for byte, at O0 and O2.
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
    project = ROOT / 'validation/tests/external_minute_statistics.gpr'
    (work / project.name).write_text('with "market_replay_sqlite.gpr";\n' + project.read_text())
    example = ROOT / 'examples/ada/example_minute_statistics.adb'
    source = example.read_text()
    start = source.index('         M.Admit')
    end = source.index('      end return;', start)
    capture = source[start:end].replace('Admit', 'SQLite.Capture').replace(
        '(Input,', '(Input, Ada.Command_Line.Argument (1),').replace(", Read'Access", '')
    program = ('with Ada.Command_Line; with Market.Replay.Intraday.SQLite;\n' + source[:start]
               + '   if Ada.Command_Line.Argument_Count = 0 then\n' + source[start:end]
               + '   else\n' + capture + '   end if;\n' + source[end:])
    marker = '      Put_Line (Name & ":" & Evidence.Count\'Image & " sessions");\n'
    identity = marker + '      Put_Line (Standard_Error, Boot.Identity (Result));\n'
    assert program.count(marker) == 1
    (work / example.name).write_text(program.replace(marker, identity))
    env = dict(os.environ, GPR_PROJECT_PATH=str(ROOT / 'gpr') + ':' + os.environ.get('GPR_PROJECT_PATH', ''))
    for opt in ('0', '2'):
        sub = 'v14-sqlite-O' + opt
        subprocess.run(['gprbuild', '-q', '-p', '-j8', '-P', work / project.name, '--subdirs=' + sub,
                        '-cargs:Ada', '-O' + opt, '-gnata', '-gnato'], env=env, check=True)
        binary = work / 'bin' / sub / example.stem
        memory, sqlite = (subprocess.run([binary, *args], capture_output=True, check=True, timeout=60)
                          for args in ([], [db]))
        assert memory.stdout == sqlite.stdout == (example.parent / 'expected' / (example.stem + '.txt')).read_bytes()
        assert memory.stderr == sqlite.stderr and len(memory.stderr.splitlines()) == 3
        print(sub, memory.stderr.decode().split())
