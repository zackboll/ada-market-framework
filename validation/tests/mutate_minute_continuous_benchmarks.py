# SPDX-License-Identifier: Apache-2.0
"""VALIDATION-013 mutation campaign.

Each fault (one or more edits) must compile and be detected for its named
reason, as judged by minute_continuous_benchmarks_detection: an exact
assertion or failure message; a changed golden plus a structured identity
result naming exactly the expected disagreements; or an exact-value oracle
discrepancy within complete, valid evidence with at least 1,000 validated
executions. Timeouts, build failures, invalid evidence and unrelated
failures abort the campaign. Every anchor must occur exactly once. Before
the campaign and after every fault a clean control checks the golden, the
identity reconstruction and the full oracle. Usage: [NAME_SUBSTRING ...]
restricts the faults run; --list prints them.
"""
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_benchmarks_detection import (  # noqa: E402
    NotDetected, assertion, identity_clean, identity_detection, message_of, oracle_clean, oracle_detection)

ROOT = Path(__file__).resolve().parents[2]
V = 'validation/src/market-validation-intraday-holdouts-continuous-benchmarks.adb'
B = 'backtest/src/market-backtest-intraday-benchmarks.adb'
P = 'backtest/src/market-backtest-intraday-portfolios.adb'
K = 'backtest/src/market-backtest-costs.adb'
X = 'validation/src/market-validation-sensitivity-scenarios.adb'
ORACLE = 'oracle'
GOLDEN = 'golden'
FAULTS = [
    # Execution architecture. An active strategy rerun cannot be written as
    # a compiling fault: no factory or strategy is reachable from Compare
    # (see docs/tasks/VALIDATION-013-mutations.txt); the monitored factory,
    # start and callback counts are asserted unchanged instead.
    ('passive execution repeated per fold', V, '               Starts.Add;\n',
     '               for K in 1 .. Count (Run) - 1 loop\n                  Starts.Add;\n               end loop;\n'
     '               Starts.Add;\n', 'no active work, one passive run each'),
    ('passive capital reset at fold boundary', V,
     '      Result := (Entry_Equity => (if First = 1 then Capital else Prior.Equity), Exit_Equity => Final.Equity,',
     '      Result := (Entry_Equity => (if First = 1 or Offset > 0 then Capital else Prior.Equity),'
     ' Exit_Equity => Final.Equity,', 'minute_benchmark_reconciliation'),
    ('pending acquisition retired at active boundary', V,
     '            R.Pending_At_Entry := Wanted and then Decided in 1 .. R.First_Evaluation - 1\n',
     '            R.Pending_At_Entry := False and then Decided in 1 .. R.First_Evaluation - 1\n',
     'case c boundary'),
    # Openings at the publication instant settle after the decision instead
    # of before it, so a target can fill at an equal-time opening.
    ('early acquisition at equal-time opening', P,
     'while Opened < Minutes and then M.Information (Next).Label <= Info.Available_At loop',
     'while Opened < Minutes and then M.Information (Next).Label < Info.Available_At loop',
     'scenario=2 phase=baseline fold 1 SETTLEMENT'),
    ('warm-up purchase', B,
     '      if Self.Mode = Cash or else Self.Chosen or else M.Information (Batch).Stage /= Replay.Evaluation\n',
     '      if Self.Mode = Cash or else Self.Chosen\n', 'WARM_UP_TARGET'),
    ('wrong passive key', V, '            if M.Key_At (Input.all, J) = Choice.Key then\n',
     '            if Ada.Strings.Unbounded."=" (M.Key_At (Input.all, J).Symbol, Choice.Key.Symbol) then\n',
     'zero passive starts minute_benchmark_definition'),
    ('incorrect allocated-capital sizing', B,
     'Budget : constant Money.Amount := (Capital / 10_000) * Rate + (Capital rem 10_000) * Rate / 10_000;',
     'Budget : constant Money.Amount := (Capital / 10_000) * Rate;', ORACLE),
    ('ignored commission', V,
     '                  Result.Commissions := Result.Commissions + E.Commission;',
     '                  null;', 'minute_benchmark_fold_costs'),
    ('incorrect adverse rounding', K,
     "        (if Direction = Buy and then Product rem BPS > 0 then 1 else 0);",
     "        (if Direction = Sell and then Product rem BPS > 0 then 1 else 0);", ORACLE),
    ('slippage charged twice', P, '      A.Slippage := A.Slippage + E.Slip;',
     '      A.Slippage := A.Slippage + 2 * E.Slip;', 'minute_benchmark_fold_costs'),
    ('missing opening treated as a fill', V,
     '               when P.Missing_Opening =>\n                  Result.Missing_Openings := Result.Missing_Openings + 1;',
     '               when P.Missing_Opening =>\n                  Result.Buys := Result.Buys + 1;',
     'minute_benchmark_active_fold'),
]
FAULTS += [
    # Attribution and analysis.
    ('incorrect fold attribution', V, 'P.Event_At (Ledger, Next).Sequence <= Offset + Last loop',
     'P.Event_At (Ledger, Next).Sequence < Offset + Last loop', 'minute_benchmark_event_order'),
    ('incorrect carried return denominator', V,
     '      Result.Period_Return := Backtest.Performance.Period_Return (Result.Entry_Equity, Result.Exit_Equity);',
     '      Result.Period_Return := Backtest.Performance.Period_Return\n'
     '        (Capital, Capital + Result.Exit_Equity - Result.Entry_Equity);', 'a1 folds'),
    ('excess-profit direction reversed', V,
     '            R.Excess_Profit := Wide (R.Active.Net_Profit) - Wide (R.Passive.Net_Profit);',
     '            R.Excess_Profit := Wide (R.Passive.Net_Profit) - Wide (R.Active.Net_Profit);', 'a1 folds'),
    ('relative return confused with arithmetic excess', V,
     '               then (True, R.Active.Period_Return.Value - R.Passive.Period_Return.Value)',
     '               then (True, (1.0 + R.Active.Period_Return.Value) / (1.0 + R.Passive.Period_Return.Value)'
     ' - 1.0)', ORACLE),
    ('unavailable fold return converted to zero', V,
     '               else (Available => False));\n            R.Passive_Decided',
     '               else (True, 0.0));\n            R.Passive_Decided', ORACLE),
    ('stale diagnostics dropped', V, '            Result.Stale_Held := Result.Stale_Held + V.Stale_Held;',
     '            null;', 'minute_benchmark_active_fold'),
    ('mismatched financial settings accepted', V,
     '        or else A.Slippage /= Settings.Slippage or else A.Model /= Settings.Model',
     '        or else A.Model /= Settings.Model', 'zero passive starts minute_benchmark_finance'),
    ('frequency mismatch accepted', V, '      elsif Rate /= Run.Rate then', '      elsif False then',
     'zero passive starts minute_benchmark_frequency'),
    ('schedule mismatch accepted', V,
     '                     if S.Day /= T.Day or else S.Label /= T.Label or else S.Available_At /= T.Available_At then',
     '                     if S.Day /= T.Day or else S.Label /= T.Label then', 'zero passive starts minute_benchmark_clock'),
    ('fold retention omitted from admission', V,
     '      Within (Result.Report_Bytes, Bounds.Report_Bytes, "report_bytes");\n', '',
     'accepted minute_benchmark_report_bytes'),
    ('comparison identity omits provenance', V, '      Frame (Hash, Item.Validation);\n', '',
     (GOLDEN, ('comparison',))),
    ('comparison identity omits passive fold evidence', V, '         Frame_Side (Hash, R.Passive);\n', '',
     (GOLDEN, ('comparison',))),
    ('incorrect sensitivity scenario settings', X,
     '      return (Settings with delta Commission => Costs.Commission, Slippage => Costs.Slippage);\n   end Apply;\n'
     '   function Identity',
     '      return (Settings with delta Commission => Costs.Commission);\n   end Apply;\n   function Identity',
     'case d 2'),
    ('passive execution failure swallowed', V,
     '            Item.Financial := new Passive.Result\'(Execute);\n',
     '            begin\n               Item.Financial := new Passive.Result\'(Execute);\n'
     '            exception\n               when Backtest.Costs.Invalid_Execution_Price =>\n'
     '                  Item.Folds.Clear;\n'
     '                  Item.Financial := new Passive.Result\'(Passive.Compare\n'
     '                    (Run.Ledger.all, Input, (Mode => Passive.Cash), Settings, Run.Rate, Rate,\n'
     '                     (Natural (Used.Scheduled), Natural (Used.Slots), (Natural (Used.Evaluations),\n'
     '                      Natural (Used.Sessions), Natural (Used.Pairs))), Profile\'Access, Inspect\'Access));\n'
     '            end;\n', 'poisoned passive accepted'),
    ('relative drawdown from absolute drawdowns', 'backtest/src/market-backtest-intraday-performance-relative.adb',
     '                  Loss : constant Integer_Value := Den - X * Q (Peak_B);',
     '                  Loss : constant Integer_Value := (Q (Peak_A) - X) * Y - (Q (Peak_B) - Y) * Y;',
     'case b drawdown'),
    ('release and session clocks confused', V, '            R.Sessions := Days_A;',
     '            R.Sessions := R.Last_Evaluation - R.First_Evaluation + 1;', (GOLDEN, ('comparison',))),
    ('passive warm-up counted in fold diagnostics', V,
     '      Skip_Warm_Up (Ledger, Warm, Next_P, Item.Notes.Warm_Up_Missing);\n',
     '      Item.Notes.Warm_Up_Missing := 0;\n', 'minute_benchmark_event_order'),
    # A standalone run is one segment, so retiring targets "at each segment"
    # must not apply; retiring after every Settlement pass instead models a
    # pending acquisition lost after its first refusal.
    ('pending target lost after refusal', P,
     '            Deferred (Slot) := E.Outcome = Insufficient_Cash;\n',
     '            Deferred (Slot) := E.Outcome = Insufficient_Cash;\n'
     '            if E.Outcome = Insufficient_Cash and not Data.Segmented then\n'
     '               P.Unresolved := (Present => False);\n            end if;\n', 'unaffordable through EOF'),
]
BIN = 'build/bin/test_minute_continuous_benchmarks'
TIMEOUT = 300


def edits(old, new):
    return ([old], [new]) if isinstance(old, str) else (old, new)


def build(work):
    """Compile (a build failure propagates, never a detection) and run the directed checks."""
    subprocess.run(['gprbuild', '-q', '-p', '-m2', '-j8', '-P', 'validation/tests/minute_continuous_benchmarks_tests.gpr',
                    '-cargs:Ada', '-O0', '-gnata', '-gnato'], cwd=work, check=True)
    return subprocess.run([work / BIN], cwd=work, capture_output=True, text=True, timeout=TIMEOUT)


def checked(command, work, timeout):
    try:
        run = subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return 'timeout', '', ''
    return run.returncode, run.stdout, run.stderr


def oracle(work):
    code, stdout, _ = checked(['python3', '-B', 'validation/tests/minute_continuous_benchmarks_oracle.py', work / BIN],
                              work, 900)
    return code, stdout


def identity(work, stdout):
    (work / 'build/mutant.out').write_text(stdout)
    return checked(['python3', '-B', 'validation/tests/minute_continuous_benchmarks_identity.py',
                    work / 'build/mutant.out'], work, 60)


def invalidate(work, path):
    for obj in [*(work / 'build/obj').rglob(path.stem + '.o'), *(work / 'build/lib').glob('*.a')]:
        obj.unlink()
    (work / BIN).unlink(missing_ok=True)


def main():
    if sys.argv[1:] == ['--list']:
        for name, *_ in FAULTS:
            print(name)
        return
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        for name in ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization',
                     'validation', 'indicators', 'filesystem'):
            shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
        golden = (work / 'validation/tests/minute_continuous_benchmarks_golden.txt').read_text()

        def control():
            run = build(work)
            run.check_returncode()
            assert run.stdout == golden, 'clean control output'
            identity_clean(*identity(work, run.stdout))
            records = oracle_clean(*oracle(work))
            return ', '.join(f"{r['executions']} validated executions {r['exact']} exact {r['ratios']} ratios"
                             for r in records)

        names = set()
        for name, unit, old, new, _ in FAULTS:
            assert name not in names, name
            names.add(name)
            olds, news = edits(old, new)
            source = (work / unit).read_text()
            for anchor in olds:
                assert source.count(anchor) == 1, (name, anchor, source.count(anchor))
        assert len(FAULTS) >= 24
        print('clean control:', control(), flush=True)
        selected = [f for f in FAULTS if not sys.argv[1:] or any(k in f[0] for k in sys.argv[1:])]
        for name, unit, old, new, reason in selected:
            path = work / unit
            source = path.read_text()
            mutated = source
            for anchor, replacement in zip(*edits(old, new)):
                mutated = mutated.replace(anchor, replacement, 1)
            assert mutated != source, name
            path.write_text(mutated)
            invalidate(work, path)
            result = build(work)
            try:
                if isinstance(reason, tuple) and reason[0] == GOLDEN:
                    if result.returncode != 0:
                        raise NotDetected('golden mutant failed unrelatedly: ' + (message_of(result.stderr) or ''))
                    if result.stdout == golden:
                        raise NotDetected('golden unchanged')
                    detail = 'golden changed and independent ' + identity_detection(*identity(work, result.stdout),
                                                                                      reason[1])
                elif reason == ORACLE:
                    if result.returncode != 0 or result.stdout != golden:
                        raise NotDetected('oracle mutant failed directed checks first: ' +
                                          (message_of(result.stderr) or 'golden'))
                    detail = 'oracle ' + oracle_detection(*oracle(work))
                else:
                    detail = 'raised: ' + assertion(result.returncode, result.stderr, reason)
            except NotDetected as error:
                raise SystemExit(f'{name}: NOT DETECTED ({error})') from error
            print(f'{name}: detected ({detail})', flush=True)
            path.write_text(source)
            invalidate(work, path)
            control()
        print(len(selected), 'mutations detected; clean controls (golden, identity and full oracle) passed')


if __name__ == '__main__':
    main()
