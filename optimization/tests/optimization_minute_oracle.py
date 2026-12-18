# SPDX-License-Identifier: Apache-2.0
"""Reuse the exact portfolio wire protocol and independent scheduled analytics."""
from pathlib import Path
import shutil
import sys
import tempfile

sys.path.insert(0, 'backtest/tests')
import performance_minute_oracle as perf


def prepare():
    # Instrument a private probe copy, not the settlement/analytics engines.
    # Keep the direct run's wire output; compare sweep fields internally.
    dest = Path('build/optimization_minute_probe')
    dest.mkdir(exist_ok=True)
    for file in Path('backtest/tests').glob('minute_portfolio_probe*.adb'):
        shutil.copy(file, dest)
    shutil.copy(Path(__file__).with_name('minute_portfolio_probe-sweep.adb'), dest)
    main = dest / 'minute_portfolio_probe.adb'
    text = main.read_text()
    for old, new in [
        ('Began : Time;', 'Period : Positive := 19; Began : Time;'),
        ('N mod 19', 'N mod Self.Period'),
        ('Mode in "bench"', 'Mode in "sweep" | "curve" | "bench"'),
        ('   procedure Execute (', '''   procedure Sweep (Input : aliased M.Snapshot; Direct : access constant X.Result := null) is separate;
   procedure Execute ('''),
        ('Item : constant X.Result :=', 'Item : aliased constant X.Result :='),
        ('      Execute (Input);', '''      if Benchmark then
         Sweep (Input);
      else
         Execute (Input);
      end if;'''),
        ('         Encoding := Clock;', '''         --  All callback output for the direct run has already been emitted.
         declare
            Sink : File_Type;
         begin
            Create (Sink, Out_File, "/dev/null");
            Set_Output (Sink);
            Sweep (Input, Item'Access);
            Set_Output (Standard_Output);
            Close (Sink);
            Saved.Set_Length (Ada.Containers.Count_Type (Sim.Calls * Boolean'Pos (Method /= Plain)));
         end;
         Encoding := Clock;''')]:
        assert text.count(old) == 1, old
        text = text.replace(old, new)
    main.write_text(text)


if __name__ == '__main__':
    if sys.argv[1:] == ['prepare']:
        prepare()
    else:
        sql = perf.ledger.sql
        sql.PROBE = sql.PROBE.parent / sys.argv[1] / sql.PROBE.name
        sql.AUDIT = perf.ledger.ROOT / 'build/obj/optimization_minute_probe/audit.so'
        with tempfile.TemporaryDirectory() as directory:
            fixture = perf.replay.Fixture(Path(directory))
            perf.fixtures(fixture)
            perf.generated(fixture)
            perf.cancellation_portfolios(fixture)
            print('minute sweep memory + SQLite:', dict(perf.counts))
