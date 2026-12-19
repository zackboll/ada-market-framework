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
        ('Began : Time;', 'Reversed : Boolean := False; Period : Positive := 19; Began : Time;'),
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
        ('   Forward, Slow : Boolean;', '   Forward, Slow : Boolean; In_Sweep : Boolean := False;'),
        ('if not Benchmark then\n         Put_Line ("C"', 'if not Benchmark and not In_Sweep then\n         Put_Line ("C"'),
        ('if not Benchmark or Mode = "retain" then', 'if not In_Sweep and (not Benchmark or Mode = "retain") then'),
        ('Evidence (Account);', 'if not In_Sweep then Evidence (Account); end if;'),
        ('if Forward then J', 'if Forward xor Self.Reversed then J'),
        ('for J in reverse 1 .. X.Instrument_Count (Account) loop',
         'for K in reverse 1 .. X.Instrument_Count (Account) loop declare J : constant Positive := '
         '(if Self.State.Reversed then X.Instrument_Count (Account) + 1 - K else K); begin'),
        ('Increase (J);\n                     end if;\n                  end if;',
         'Increase (J);\n                     end if;\n                  end if; end;'),
        ('         Encoding := Clock;', """         In_Sweep := True;
         Sweep (Input, Item'Access);
         In_Sweep := False;
         Encoding := Clock;""")]:
        assert text.count(old) == (2 if old == "Evidence (Account);" else 1), old
        text = text.replace(old, new)
    main.write_text(text.replace('Recommend (Batch :', 'Recommend (Reversed : Boolean; Batch :')
                    .replace('Recommend (Batch,', 'Recommend (Self.State.Reversed, Batch,'))
    # Do not mutate the direct oracle's diagnostics from worker callbacks.
    plan = dest / 'minute_portfolio_probe-recommend.adb'
    text = plan.read_text().replace('Recommend (Batch :', 'Recommend (Reversed : Boolean; Batch :')
    text = text.replace('if Forward then', 'if Forward xor Reversed then')
    text = text.replace('if Mode = "assess" or not Benchmark then',
                        'if not In_Sweep and (Mode = "assess" or not Benchmark) then')
    start = text.index('      Construction :=', text.index('Plan : constant'))
    end = text.index('      for J in 1 .. Width loop', start)
    plan.write_text(text[:start] + '      if not In_Sweep then\n' + text[start:end] + '      end if;\n' + text[end:])


def zero_equity(fixture):
    # Two commissions consume the initial balance. The loss to zero is
    # defined; only subsequent periods start with an undefined denominator.
    unit = perf.UNIT
    key = perf.replay.key('A')
    tomorrow = perf.START + perf.DAY
    times = [perf.START + i * perf.MIN for i in range(5)] + [tomorrow]
    lines, result = perf.compare(
        fixture, [(perf.START, 5), (tomorrow, 1)],
        perf.replay.scope(perf.START, perf.START, tomorrow, 0), [key],
        [perf.bar(key, t, unit) for t in times], {(1, 1): unit, (3, 1): 0},
        ceiling=unit, capital=2 * unit, fixed=unit, rate=0, slip=0)
    assert [(e[0], e[5]) for e in result[3] if e[1] == 'FILLED'] == [(3, 'BUY'), (5, 'SELL')]
    assert [v for _, v in result[5]] == [2 * unit, unit, unit, 0, 0, 0]
    # compare checks every field, including net loss, drawdown and CAGR.
    # Pin both clocks and the unavailable mean, volatility and Sharpe here.
    for line, periods in zip(lines[1:3], [(6, 4, 2), (2, 1, 1)], strict=True):
        summary = line.split()
        assert tuple(map(int, summary[1:4])) == periods
        assert summary[7:10] == ['-', '-', '-']
    print('zero equity passed memory and SQLite')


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
            zero_equity(fixture)
            assert perf.counts['cases'] == 2 * 1022
            print('minute sweep memory + SQLite:', dict(perf.counts))
