# SPDX-License-Identifier: Apache-2.0
"""Compile isolated HEAD exports. Only a targeted runtime disagreement counts."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import subprocess
import tarfile
import tempfile

CORE = 'planning'
API = 'intraday-allocation'
ENGINE = 'intraday-portfolios'
# (name, unit, unique old, replacement, required diagnostic). Financial and
# allocation streams are checked before comparing the golden SHA-256 pair.
FAULTS = [
    ('individual', CORE, 'Desired, T.Individual_Cap);', 'Desired, Money.Amount\'Last);'),
    ('aggregate', CORE, 'Desired, Aggregate_Cap);', 'Desired, Money.Amount\'Last);'),
    ('reserve', CORE, 'Raw_Budget - T.Required_Reserve', 'Raw_Budget'),
    ('reserve-floor', CORE, 'Settings.Cash_Reserve, Up => True', 'Settings.Cash_Reserve, Up => False'),
    ('exposure-floor', CORE, 'Product rem Money.Scale /= 0', 'False'),
    ('fixed', API, 'Run.Commission, Run.Slippage', '(0, Run.Commission.Rate), Run.Slippage'),
    ('proportional', API, 'Run.Commission, Run.Slippage', '(Run.Commission.Fixed, 0), Run.Slippage'),
    ('slippage', API, 'Run.Commission, Run.Slippage', 'Run.Commission, 0'),
    ('desired-as-held', API, '(Pos.Shares, Pos.Market_Value,',
     '((if Pos.Desired.Present then Pos.Desired.Target else Pos.Shares), Pos.Market_Value,'),
    ('ignore-pending', CORE, 'if Keep and then Risk.Pending_Buy', 'if False and then Risk.Pending_Buy'),
    ('count-twice', CORE, 'if Keep and then Risk.Pending_Buy', 'if Risk.Pending_Buy'),
    ('sell-credit', CORE, 'Publish (Row, Work (Slot).Target);',
     'Projection.Purchase_Cost := Projection.Purchase_Cost - Risk.Held_Exposure; Publish (Row, Work (Slot).Target);'),
    ('insertion', CORE, 'Rank => Item.Rank, Target => Item.Target);',
     'Rank => Index, Target => Item.Target); end;', 'permutation'),
    ('ties', CORE, 'Work (Slot).Rank < Work (Best).Rank', 'Work (Slot).Rank <= Work (Best).Rank'),
    ('absent', CORE, 'Keep := Row.Reasons (Warm_Up) or else Row.Reasons (Missing_Observation);',
     'Keep := Row.Reasons (Warm_Up);', 'published absent slot'),
    ('warm', CORE, 'Keep := Row.Reasons (Warm_Up) or else Row.Reasons (Missing_Observation);',
     'Keep := Row.Reasons (Missing_Observation);', 'published warm-up'),
    ('zero', CORE, 'if Work (Slot).Seen then', 'if Work (Slot).Seen and then Work (Slot).Target /= 0.0 then'),
    ('cancel', CORE, 'Approved > H or else (Risk.Desired.Present and then Risk.Desired.Shares /= H)', 'Approved > H'),
    ('gap', ENGINE, 'Stats.Missing_Openings := Stats.Missing_Openings + 1;', 'Deferred (Slot) := Pending.Present; Stats.Missing_Openings := Stats.Missing_Openings + 1;'),
    ('refusal', API, 'Cash_Deferred => P.Cash_Deferred (Account, Slot)', 'Cash_Deferred => False'),
    ('unknown-cost', CORE, 'and then Projection.Cost_Known and then Price', 'and then Price'),
    ('ceiling', CORE, "Shares'Min (Settings.Ceiling, Ceiling)", "Shares'Max (Settings.Ceiling, Ceiling)"),
    ('over-budget', CORE, 'Cash_Budget (Budget, Price, Settings.Commission, Limit)',
     'Cash_Budget (Budget + 1, Price, Settings.Commission, Limit)'),
    # Use an actual unreleased close from the opening cursor on an absent
    # release. Keep its stale origin so correspondence alone cannot detect it.
    ('future', ENGINE, 'Value_Release (Data, Batch, Released);', '''Value_Release (Data, Batch, Released);
               if Released = 3 and then Opened < Minutes and then not M.Available (Batch, 1)
                 and then M.Available (Next, 1) and then Data.Cells (Released, 1).Origin /= 0 then
                  Data.Cells (Released, 1).Close := Bars.Close_Price (M.Observation (Next, 1));
               end if;'''),
]

# These failures must be exact reason-only differences on otherwise equal
# allocation rows. The original gate bypasses both mark-based checks.
GATE = 'if not Row.Reasons (Missing_Valuation) and then Projection.Cost_Known and then Price > 0.0 then'
START = 'if Risk.Quality /= Unmarked then'
BOOK = 'Aggregate_Target < Desired;'
POSITION = 'Individual_Target < Desired;'
FAULTS.extend([
    ('cost-gate', CORE, START, GATE + ' ' + START,
     "A reasons missing=['AGGREGATE_LIMIT', 'INDIVIDUAL_LIMIT'] extra=[]"),
    ('hide-individual', CORE, POSITION, 'Price > 0.0 and then ' + POSITION,
     "A reasons missing=['INDIVIDUAL_LIMIT'] extra=[]"),
    ('hide-aggregate', CORE, BOOK, 'Projection.Cost_Known and then ' + BOOK,
     "B reasons missing=['AGGREGATE_LIMIT'] extra=[]"),
    ('hide-pressure', CORE, 'if Has_Pending and then Retained.Exposure',
     'if Price > 0.0 and then Has_Pending and then Retained.Exposure',
     "D reasons missing=['PENDING_COMMITMENTS'] extra=[]"),
    ('false-individual', CORE, POSITION, 'not Projection.Cost_Known or else ' + POSITION,
     "C reasons missing=[] extra=['INDIVIDUAL_LIMIT']"),
])


def trial(fault=None):
    with tempfile.TemporaryDirectory(prefix='allocation-fault-') as tmp:
        dest = Path(tmp)
        with subprocess.Popen(['git', 'archive', HEAD], stdout=subprocess.PIPE) as proc:
            with tarfile.open(fileobj=proc.stdout, mode='r|*') as files:
                files.extractall(dest, filter='data')
            assert proc.wait() == 0
        if fault:
            name, unit, old, new, *diagnostic = fault
            path = dest/f'backtest/src/market-backtest-{unit}.adb'
            source = path.read_text()
            assert source.count(old) == 1, name
            if name == 'cost-gate':
                assert source.count(GATE) == 1
                source = source.replace(GATE, 'end if; ' + GATE)
            if name == 'insertion':
                assert source.count('for Item of Requests loop') == 1
                assert source.count('Rank => Item.Rank') == 1
                source = source.replace('for Item of Requests loop',
                                        'for Index in Requests\'Range loop declare Item : Request renames Requests (Index); begin')
            path.write_text(source.replace(old, new))
        subprocess.run(['gprbuild', '-q', '-p', '-j5', '-P', 'backtest/tests/portfolio_minute_probe.gpr'],
                       cwd=dest, check=True)
        # Read-only test tools; each worker has its own SQLite fixture and probe.
        for tool in ('bin/market-storage', 'obj/portfolio_minute_probe/audit.so'):
            (dest/'build'/tool).symlink_to(Path.cwd()/'build'/tool)
        args = ['python3', '-B', 'backtest/tests/allocation_minute_oracle.py', '--controls']
        if fault and diagnostic and ' reasons missing=' in diagnostic[0]:
            # Earlier cancellation controls can also expose the missing flags.
            # Demand the named boundary fixture, not that incidental mismatch.
            args.append('--diagnostics-only')
        p = subprocess.run(args,
                           cwd=dest, text=True, capture_output=True, timeout=60)
        if fault:
            expected = diagnostic[0] if diagnostic else 'trace mismatch'
            assert p.returncode and expected in p.stderr, (name, p.stderr[-650:])
            if ' reasons missing=' in expected:
                assert p.returncode == 1 and p.stderr.splitlines()[-1] == 'AssertionError: ' + expected
            print(name, p.stderr.splitlines()[-1][:220], flush=True)
        else:
            assert p.returncode == 0, p.stderr
            print('clean passed', HEAD, flush=True)


if __name__ == '__main__':
    os.umask(0o077)
    HEAD = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    trial()
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(trial, FAULTS))
    trial()
