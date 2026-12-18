# SPDX-License-Identifier: Apache-2.0
"""Each fault gets a fresh checked build and a named financial assertion."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import subprocess
import tempfile

B = 'benchmarks'
R = 'performance-relative'
P = 'portfolios'
FAULTS = [
    ('same time', 'opening', P, [('M.Information (Next).Label <= Info.Available_At',
                                  'M.Information (Next).Label < Info.Available_At'),
                                 ('Pending.Origin.Available_At >= Info.Label',
                                  'Pending.Origin.Available_At > Info.Label')]),
    # Size at the next eligible $11 opening in C instead of the known $10 close.
    ('future opening', 'sizing', B, [
        ('Starts : Natural := 0;', 'Starts : Natural := 0; Future : Bars.Price;'),
        ('Self : Passive (Choice.Mode)', '''function Peek return Bars.Price is
            Cursor : M.Session := M.Initialize (Input);
            Batch : M.Batch;
         begin
            while M.Has_Next (Cursor) loop
               M.Advance (Cursor, Batch);
               if M.Information (Batch).Label > P.Valuation_At (Strategy, 1).Timing.Available_At
                 and then M.Available (Batch, Slot)
               then
                  return Bars.Open_Price (M.Observation (Batch, Slot));
               end if;
            end loop;
            return Bars.Price'Last;
         end Peek;
         Self : Passive (Choice.Mode)'''),
        ('Slot, False, 0);', 'Slot, False, 0, Peek);'),
        ('Bars.Close_Price (M.Observation (Batch, Self.Slot))', 'Self.Future')]),
    ('resubmit', 'once', B, [('or else Self.Chosen or else', 'or else')]),
    ('commission', 'fee', P, [('E.Fee := Costs.Fee (Settings.Commission, E.Notional);', 'E.Fee := 0;')]),
    ('alignment', 'alignment', R, [('or else A.Available_At /= B.Available_At', '')]),
    ('UTC date', 'trading day', 'performance', [('Next.Timing.Day /= V.Timing.Day',
                                                'Next.Timing.Available_At (1 .. 10) /= V.Timing.Available_At (1 .. 10)')]),
    ('skip scheduled stale', 'missing', R, [
        ("D := (others => (Available => False));", """D := (others => (Available => False));
            if not Sessions and then Release_At (Right, I).Stale_Held > 0
              and then Release_At (Left, I).Stale_Held = 0
            then
               Stats.Count := Stats.Count - 1;
               goto Next_Row;
            end if;"""),
        ('      end loop;\n      if Stats.Undefined', '         <<Next_Row>>\n      end loop;\n      if Stats.Undefined')]),
    ('rounded subtraction', 'active', R, [('Real (Num) / Real (Den)',
        'Ratio (A.Equity - Prior_A) / Ratio (Prior_A) - Ratio (B.Equity - Prior_B) / Ratio (Prior_B)')]),
    ('rounded peak', 'ordering', R, [('if Loss < 0 then',
                                     'if Ratio (A.Equity) / Ratio (B.Equity) > Ratio (Peak_A) / Ratio (Peak_B) then')]),
    ('strict recovery', 'recovery', R, [('Worst.Trough /= 0 and Worst.Recovery = 0',
                                        'Worst.Trough /= 0 and Worst.Recovery = 0 and Loss < 0')]),
    ('annualization', 'annual', R, [('Math.Sqrt (Ratio (T.Strategy.Sessions_Per_Year))', 'Math.Sqrt (252.0)')]),
    ('zero prior', 'zero', R, [('Stats.Undefined := Stats.Undefined + 1;', 'D.Active := (True, 0.0);')]),
    ('identity', 'identity', R, [('Number (V.Stale_Flat);', '')]),
]


def variant(fault):
    name, diagnostic, unit, edits = fault
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for folder in ('gpr', 'src', 'backtest', 'storage/interface', 'replay/src', 'strategies/src',
                       'sync/planner', 'filesystem'):
            shutil.copytree(folder, root/folder)
        body = root/f'backtest/src/market-backtest-intraday-{unit}.adb'
        source = body.read_text()
        for old, new in edits:
            if source.count(old) != 1:
                raise ValueError(name, old)
            source = source.replace(old, new)
        body.write_text(source)
        subprocess.run(['gprbuild', '-p', '-q', '-j5', '-P', 'backtest/tests/portfolio_minute_tests.gpr',
                        'test_benchmarks_minute.adb'], cwd=root, check=True, timeout=180)
        p = subprocess.run([root/'build/bin/test_benchmarks_minute'], text=True, capture_output=True, timeout=30)
        if edits:
            if p.returncode <= 0 or p.stderr.strip() != 'raised PROGRAM_ERROR : benchmark:'+diagnostic:
                raise RuntimeError(name, p.returncode, p.stdout, p.stderr)
        else:
            p.check_returncode()
            assert not p.stderr and p.stdout.strip() == 'minute benchmarks core passed'
        print(name, 'detected: '+diagnostic if edits else 'passed', flush=True)


if __name__ == '__main__':
    clean = ('clean', '', B, [])
    variant(clean)
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(variant, FAULTS))
    variant(clean)
