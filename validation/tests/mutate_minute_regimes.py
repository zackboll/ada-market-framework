# SPDX-License-Identifier: Apache-2.0
"""Compile one isolated fault at a time. Fail closed on any unexpected outcome."""
from pathlib import Path
import shutil
import subprocess
import tempfile

from minute_regimes_oracle import cases, execute

ROOT = Path(__file__).resolve().parents[2]
TREES = ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization', 'validation',
         'indicators', 'filesystem')
G = Path('validation/src/market-validation-intraday-regimes.adb')
A = G.with_name(G.stem+'-analysis.adb')
PROJECT = 'validation/tests/minute_regimes_tests.gpr'
BIN = 'build/bin/test_minute_regimes'
# Inject an otherwise unavailable observation using an independent cursor.
LEAK = '''function Leak (Offset : Natural) return Units is
               Other : Minute.Session := Minute.Initialize (Input);
               B : Minute.Batch;
               K : Positive := (if Prior = 0 then 1 else Stamp (Prior).Sequence + 1);
            begin
               for Day in 0 .. Offset loop
                  while K < Last and then Scheduled (K).Day = Scheduled (K + 1).Day loop
                     K := K + 1;
                  end loop;
                  exit when Day = Offset or K = Last;
                  K := K + 1;
               end loop;
               for J in 1 .. K loop
                  Minute.Advance (Other, B);
               end loop;
               return (if Minute.Available (B, Slot) then
                 Units'Integer_Value (Bars.Close_Price (Minute.Observation (B, Slot))) else 0);
            end Leak;
            procedure Evaluate'''
RECON = 'PROGRAM_ERROR : regime reconciliation'
DEPTH = 'PROGRAM_ERROR : session drawdown presence'
COORD = 'PROGRAM_ERROR : session drawdown coordinates'
FAULTS = [
    ('current close', G, [("procedure Evaluate (I,", LEAK + " (I,"), ('Move : constant Units := Close (Prior)',
                                                         'Move : constant Units := Leak (0)')], 'prior trend reading'),
    ('future volatility', G, [("procedure Evaluate (I,", LEAK + " (I,"), ('M2 / Real (Rules.Window - 1)',
        '(M2 + Real (Leak (1))) / Real (Rules.Window - 1)')], 'sample sigma'),
    ('opening equality', G, [('Available_At >= O.Label', 'Available_At > O.Label')], 'opening tie'),
    ('double lag', G, [('Stamp (Prior).Available_At >= O.Label',
        '''Market.Collection.Intraday.Release_At (Stamp (Prior).Label,
        2 * (Natural (Ada.Calendar."-" (Instant (Stamp (Prior).Available_At), Instant (Stamp (Prior).Label))) - 60))
        >= O.Label'''), ('with GNAT.SHA256;', 'with GNAT.SHA256; with Ada.Calendar.Formatting; with Market.Collection.Intraday;'),
        ('   use Daily;', '''   use Daily;
   function Instant (T : Collection.Timestamp) return Ada.Calendar.Time is
     (Ada.Calendar.Formatting.Value (T (1 .. 10) & ' ' & T (12 .. 19)));''')], 'single lag'),
    ('UTC day', G, [('Scheduled (J + 1).Day = Scheduled (I).Day',
                    'Scheduled (J + 1).Label (1 .. 10) = Scheduled (I).Label (1 .. 10)')], 'overnight clipping'),
    ('forward fill endpoint', G, [('Minute.Observation (Batch, Slot))) else 0',
        'Minute.Observation (Batch, Slot))) elsif Prior > 0 then Close (Prior) else 0')], 'endpoint gap'),
    ('skip missing session', G, [('Store (J);', 'if Minute.Available (Batch, Slot) then Store (J); end if;')],
     'endpoint gap'),
    ('short window', G, [('C.Sigma := Window (Rules.Window);', 'C.Sigma := Window (Rules.Window - 1);')], 'full window'),
    ('strict trend', G, [('10_000 <= -Bound', '10_000 < -Bound')], 'trend equality'),
    ('population variance', G, [('M2 / Real (Rules.Window - 1)', 'M2 / Real (Rules.Window)')], 'sample sigma'),
    ('no scaling', G, [('Math.Sqrt (Real (Rules.Periods))', '1.0')], 'volatility scaling'),
    ('omit unknown', A, [('C.Scheduled := C.Scheduled + 1;',
                          'if T.Label /= Unknown then C.Scheduled := C.Scheduled + 1; end if;')], 'unknown attribution'),
    ('no self edges', G, [('if C.Ordinal > 1 then', 'if C.Ordinal > 1 and Previous /= C.Label then')], 'self transitions'),
    ('fold refund', A, [('Q (A.After) - Q (A.Before)', 'Q (A.After) - Q (Initial)')], RECON),
    ('attribute warmup', A, [('R.Scheduled := E.Count;',
        'R.Scheduled := E.Count + S.Session_At (Input, 1).Strategy.Sequence - S.At_Ordinal (Input, 1).Sequence;')],
     'warmup excluded'),
    ('passive replaces strategy', A, [('C.Benchmark := C.Benchmark + Gain;',
        'C.Profit := C.Profit - Change + Gain; C.Benchmark := C.Benchmark + Gain;')], RECON),
    ('reverse excess', A, [('C.Profit - C.Benchmark;', 'C.Benchmark - C.Profit;')], RECON),
    ('zero return invented', A, [('C.Undefined := C.Undefined + 1;', 'Add (C.Returns, M.All_S, 0.0, Zero);')],
     'zero return'),
    ('repeat fees', A, [(' - Q (Previous.Commissions)', '')], RECON),
    ('double slip', A, [('C.Slippage := C.Slippage + Period.Slippage;',
                        'C.Slippage := C.Slippage + Period.Slippage; C.Profit := C.Profit - Period.Slippage;')], RECON),
    ('ignore held', A, [('C.Stale := C.Stale + A.Stale_Marks;', 'C.Stale := 0;')], 'stale endpoints'),
    ('reset by label', A, [('Step (R, (I,', 'if T.Label /= Peak.Label then Peak.Equity := A.After; end if; Step (R, (I,')], DEPTH),
    ('reset each one-session fold', A, [('Step (R, (I,', 'if I > 1 then Peak.Equity := A.After; end if; Step (R, (I,')], DEPTH),
    ('latest equal peak', A, [('if High > Peak.Equity', 'if High >= Peak.Equity')], COORD),
    ('late recovery', A, [('if Underwater > 0 then\n               Finish',
                           'if Underwater > 0 and High > Peak.Equity then\n               Finish')], COORD),
    ('omit reference', G, [('Frame (Hash, Minute.Digest (Input.all));', '')], 'clock/3'),
    ('omit threshold', G, [("Frame (Hash, Rules.Trend_Bps'Image);", '')], 'clock/3'),
    ('omit parent', A, [('Frame (Hash, E.Parent);', '')], 'report/3'),
    ('ignore lookback budget', G, [(' or Capacity > Limits.Lookback', '')], 'admission'),
    ('unchecked narrow product', G, [('Bound : constant Units := Base * Units (Rules.Trend_Bps);',
        '''type Narrow is mod 2 ** 45;
                     Bound : constant Units := Units (Narrow (Base) * Narrow (Rules.Trend_Bps));''')], 'wide cross product'),
]


def build(work):
    subprocess.run(['gprbuild', '-p', '-q', '-m2', '-j4', '-P', PROJECT, '-cargs:Ada', '-O0', '-gnata', '-gnato'],
                   cwd=work, timeout=300, check=True)
    return subprocess.run([work / BIN], cwd=work, text=True, capture_output=True, timeout=60)


def invalidate(work, path):
    for obj in [*(work / 'build/obj').rglob(path.stem+'.o'), work / 'build/lib/libmarket_validation.a', work / BIN]:
        obj.unlink(missing_ok=True)


def check(work, reason=None):
    proc = build(work)
    if reason in (None, 'clock/3', 'report/3'):
        if proc.returncode or proc.stdout != 'directed ok\n' or proc.stderr:
            return False, proc.stderr[:250]
        errors, _ = execute(work / BIN, list(cases()))
        if not reason:
            return not errors, str(errors)[:200]
        return bool(errors and errors[0].startswith('1/'+reason+':')), str(errors[:1])
    diagnostic = reason if ' : ' in reason else 'ADA.ASSERTIONS.ASSERTION_ERROR : '+reason
    return (proc.returncode == 1 and not proc.stdout and proc.stderr.strip() == 'raised '+diagnostic,
            proc.stderr.strip()[:200])


def main():
    failures = []
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        for name in TREES:
            shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
        for name, unit, edits, _ in FAULTS:
            for anchor, _ in edits:
                if (work / unit).read_text().count(anchor) != 1:
                    raise ValueError((name, anchor))
        if not check(work)[0]:
            raise SystemExit('bad clean control')
        print('O0 -gnata -gnato clean control: directed and full independent oracle passed', flush=True)
        for name, unit, edits, reason in FAULTS:
            path = work / unit
            source = mutated = path.read_text()
            for anchor, replacement in edits:
                mutated = mutated.replace(anchor, replacement, 1)
            try:
                path.write_text(mutated)
                invalidate(work, path)
                ok, detail = check(work, reason)
                if ok:
                    print(f'{name}: compiled; detected: {reason}', flush=True)
                else:
                    print(f'{name}: NOT DETECTED: {detail}', flush=True)
                    failures.append(name)
            finally:
                path.write_text(source)
                invalidate(work, path)
                if path.read_bytes() != (ROOT / unit).read_bytes():
                    raise SystemExit('restoration failed')
        if not check(work)[0] or failures:
            raise SystemExit('restored control or faults failed: '+str(failures))
        print(len(FAULTS), 'detected; byte restoration and final clean control passed')


if __name__ == '__main__':
    main()
