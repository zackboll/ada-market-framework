# SPDX-License-Identifier: Apache-2.0
"""Compile one isolated fault at a time. Fail closed on any unexpected outcome.

A directed fault must raise exactly its named exception and message. An identity
fault must leave complete valid evidence whose discrepancies are, in every
experiment, exactly the digests that the model predicts for the omitted field.
"""
from collections import Counter
from pathlib import Path
import shutil
import subprocess
import tempfile

from minute_regimes_oracle import campaign, cases, describe, omission, run_precision, validate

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
OMIT = 'digests without '
# Digest fields that bind each omitted field, with records per experiment. The
# timeline identity enters both reports; the parent enters only its own report.
DEPENDENTS = {'reference': {'clock/3': 1, 'report/3': 2}, 'threshold': {'clock/3': 1, 'report/3': 2},
              'parent': {'report/3': 2}}
# The floating recurrences that exact sums replaced, for one moment at a time.
WELFORD = [('Total, Squares : Sum := Zero;', 'Total, Squares : Sum := Zero; Mean, M2 : Real := 0.0;'),
           ('M.Total := M.Total + Scaled;', '''declare
         Diff : constant Real := X - M.Mean;
      begin
         M.Mean := M.Mean + Diff / Real (D.Defined);
         M.M2 := M.M2 + Diff * (X - M.Mean);
      end;
      M.Total := M.Total + Scaled;''')]
MEAN = '(if abs M.Total < N then 0.0 else To_Real (M.Total) / 10.0 ** Places / Count)'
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
    ('zero return invented', A, [('C.Undefined := C.Undefined + 1;', 'Add (C.Returns, M.All_S, 0.0, Zero, Q (1));')],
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
    ('omit reference', G, [('Frame (Hash, Minute.Digest (Input.all));', '')], OMIT + 'reference'),
    ('omit threshold', G, [("Frame (Hash, Rules.Trend_Bps'Image);", '')], OMIT + 'threshold'),
    ('omit parent', A, [('Frame (Hash, E.Parent);', '')], OMIT + 'parent'),
    ('ignore lookback budget', G, [(' or Capacity > Limits.Lookback', '')], 'admission'),
    ('unchecked narrow product', G, [('Bound : constant Units := Base * Units (Rules.Trend_Bps);',
        '''type Narrow is mod 2 ** 45;
                     Bound : constant Units := Units (Narrow (Base) * Narrow (Rules.Trend_Bps));''')], 'wide cross product'),
    ('running mean', A, WELFORD + [(MEAN, 'M.Mean')], 'cancelled mean'),
    ('unshifted deviation', A, WELFORD + [(
        'Math.Sqrt (To_Real (N * M.Squares - M.Total * M.Total) / Count / (Count - 1.0)) / 10.0 ** Places',
        'Math.Sqrt (M.M2 / (Count - 1.0))')], 'lost dispersion'),
    ('eighteen places', A, [('Places : constant := 168;', 'Places : constant := 18;')], 'lost dispersion'),
    ('population deviation', A, [('/ Count / (Count - 1.0))', '/ Count / Count)')], 'sample deviation'),
    ('keep truncation residue', A, [(MEAN, 'To_Real (M.Total) / 10.0 ** Places / Count')], 'zero mean'),
    ('unordered mean', A, [("Real'Min (D.Best.Value, Real'Max (D.Worst.Value, Mean))", 'Mean')], 'mean order'),
    ('active sign reversed', A, [('To_Real (Num) / To_Real (Den), Num, Den)', 'To_Real (Num) / To_Real (Den), -Num, Den)')],
     'active signs'),
]


def build(work):
    subprocess.run(['gprbuild', '-p', '-q', '-m2', '-j4', '-P', PROJECT, '-cargs:Ada', '-O0', '-gnata', '-gnato'],
                   cwd=work, timeout=300, check=True)
    return subprocess.run([work / BIN], cwd=work, text=True, capture_output=True, timeout=60)


def invalidate(work, path):
    for obj in [*(work / 'build/obj').rglob(path.stem+'.o'), work / 'build/lib/libmarket_validation.a', work / BIN]:
        obj.unlink(missing_ok=True)


def omitted(data, fixtures, field):
    """Judge an identity fault on every discrepancy, never on a sample.

    validate raises for incomplete, reordered or impossible evidence. Otherwise
    the ordered list of experiment, record, field, observed and expected digest
    must equal the model's, and its size must follow from the dependencies.
    """
    try:
        errors, _ = validate(data, fixtures)
    except ValueError as error:
        return False, 'invalid evidence: '+str(error)[:200]
    counts = Counter(e[2] for e in errors)
    due = Counter({name: n*len(fixtures) for name, n in DEPENDENTS[field].items()})
    if counts != due or errors != omission(data, fixtures, field):
        return False, 'unexpected discrepancies: '+describe(errors, 2)[:300]
    return True, ', '.join(f'{n} {name}' for name, n in sorted(due.items()))+' and no other discrepancy'


def check(work, reason=None):
    proc = build(work)
    if reason is None or reason.startswith(OMIT):
        if proc.returncode or proc.stdout != 'directed ok\n' or proc.stderr:
            return False, proc.stderr[:250]
        fixtures = list(cases())
        try:
            data = campaign(work / BIN, fixtures)
            inexact, _ = run_precision(work / BIN)
            errors, _ = validate(data, fixtures) if reason is None else ([], None)
        except (ValueError, subprocess.TimeoutExpired) as error:
            return False, str(error)[:250]
        if inexact or errors:
            return False, describe(errors+inexact)[:300]
        return omitted(data, fixtures, reason[len(OMIT):]) if reason else (True, 'clean')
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
        print('O0 -gnata -gnato clean control: directed, full independent oracle and precision paths passed', flush=True)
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
                    print(f'{name}: compiled; detected: {reason}' + (f' ({detail})' if reason.startswith(OMIT) else ''), flush=True)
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
