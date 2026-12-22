# SPDX-License-Identifier: Apache-2.0
"""VALIDATION-013 mutation campaign.

Each fault (one or more edits) must compile and be detected for its named
reason, as judged by minute_continuous_benchmarks_detection: exactly the
expected exception and message; a changed golden plus a structured identity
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
    ASSERTION, EXECUTION, NotDetected, assertion, identity_clean, identity_detection, message_of, oracle_clean, oracle_detection)

ROOT = Path(__file__).resolve().parents[2]
V = 'validation/src/market-validation-intraday-holdouts-continuous-benchmarks.adb'
B = 'backtest/src/market-backtest-intraday-benchmarks.adb'
P = 'backtest/src/market-backtest-intraday-portfolios.adb'
K = 'backtest/src/market-backtest-costs.adb'
X = 'validation/src/market-validation-sensitivity-scenarios.adb'
ORACLE = 'oracle'          # (ORACLE, campaign)
GOLDEN = 'golden'          # (GOLDEN, disagreeing identities)
REPEATED = 'extra passive portfolio executed for each later fold'
CORRUPT = ('            if K = 2 then\n               R.Excess_Profit := R.Excess_Profit + 1;\n            end if;\n'
           '            Item.Folds.Append (R);\n')
FAULTS = [
    # Execution architecture. An active strategy rerun cannot be written as
    # a compiling fault: no factory or strategy is reachable from Compare
    # (see docs/tasks/VALIDATION-013-mutations.txt); the monitored factory,
    # start and callback counts are asserted unchanged instead.
    # The extra run is a complete second portfolio on the same inputs, its
    # result discarded. Compare's own counter still advances once, so only
    # the engine's count of started portfolios can show it.
    (REPEATED, V, '               Starts.Add;\n',
     '               Starts.Add;\n'
     '               for K in 2 .. Count (Run) loop\n'
     '                  declare\n'
     '                     Extra : constant Passive.Result := Passive.Compare\n'
     '                       (Run.Ledger.all, Input, Choice, Settings, Run.Rate, Rate,\n'
     '                        (Natural (Used.Scheduled), Natural (Used.Slots),\n'
     '                         (Natural (Used.Evaluations), Natural (Used.Sessions), Natural (Used.Pairs))));\n'
     '                  begin\n'
     '                     pragma Assert (Passive.Execution (Extra).Passive_Runs = 1);\n'
     '                  end;\n'
     '               end loop;\n', (ASSERTION, '3 comparisons started 6 passive portfolios')),
    ('passive fold entry equity reset to starting capital', V,
     '      Result := (Entry_Equity => (if First = 1 then Capital else Prior.Equity), Exit_Equity => Final.Equity,',
     '      Result := (Entry_Equity => (if First = 1 or Offset > 0 then Capital else Prior.Equity),'
     ' Exit_Equity => Final.Equity,', (EXECUTION, 'minute_benchmark_reconciliation')),
    ('pending-at-entry flag cleared at active boundary', V,
     '            R.Pending_At_Entry := Wanted and then Decided in 1 .. R.First_Evaluation - 1\n',
     '            R.Pending_At_Entry := False and then Decided in 1 .. R.First_Evaluation - 1\n',
     (ASSERTION, 'case c boundary')),
    # Openings at the publication instant settle after the decision instead
    # of before it, and the ledger's causality guard admits them. The check
    # that must fail has an active side that never requests a target.
    ('passive acquisition at the equal-time opening', P,
     ['while Opened < Minutes and then M.Information (Next).Label <= Info.Available_At loop',
      'Pending.Origin.Available_At >= Info.Label'],
     ['while Opened < Minutes and then M.Information (Next).Label < Info.Available_At loop',
      'Pending.Origin.Available_At > Info.Label'],
     (ASSERTION, 'passive equal-time opening is ineligible')),
    ('purchases settle before sales', P, 'type Pass_Kind is (Gap, Sale, Purchase);',
     'type Pass_Kind is (Gap, Purchase, Sale);', (ORACLE, 'v2')),
    ('passive decision during warm-up', B,
     '      if Self.Mode = Cash or else Self.Chosen or else M.Information (Batch).Stage /= Replay.Evaluation\n',
     '      if Self.Mode = Cash or else Self.Chosen\n', ('MARKET.STRATEGIES.INVALID_DECISION', 'WARM_UP_TARGET')),
    ('unknown passive key admitted', V, '            if M.Key_At (Input.all, J) = Choice.Key then\n',
     '            if J = 1 then\n',
     (ASSERTION, 'zero passive starts minute_benchmark_definition')),
    ('incorrect allocated-capital sizing', B,
     'Budget : constant Money.Amount := (Capital / 10_000) * Rate + (Capital rem 10_000) * Rate / 10_000;',
     'Budget : constant Money.Amount := (Capital / 10_000) * Rate;', (ASSERTION, 'zero passive fill RECOVERS')),
    ('commission omitted from fold attribution', V,
     '                  Result.Commissions := Result.Commissions + E.Commission;',
     '                  null;', (EXECUTION, 'minute_benchmark_fold_costs')),
    ('incorrect adverse rounding', K,
     "        (if Direction = Buy and then Product rem BPS > 0 then 1 else 0);",
     "        (if Direction = Sell and then Product rem BPS > 0 then 1 else 0);", (ORACLE, 'v1')),
    ('cumulative slippage counted twice', P, '      A.Slippage := A.Slippage + E.Slip;',
     '      A.Slippage := A.Slippage + 2 * E.Slip;', (EXECUTION, 'minute_benchmark_fold_costs')),
    ('missing opening counted as a purchase', V,
     '               when P.Missing_Opening =>\n                  Result.Missing_Openings := Result.Missing_Openings + 1;',
     '               when P.Missing_Opening =>\n                  Result.Buys := Result.Buys + 1;',
     (EXECUTION, 'minute_benchmark_reconciliation')),
]
FAULTS += [
    # Attribution and analysis.
    ('last opening of a fold attributed to the next', V, 'P.Event_At (Ledger, Next).Sequence <= Offset + Last loop',
     'P.Event_At (Ledger, Next).Sequence < Offset + Last loop', (EXECUTION, 'minute_benchmark_event_order')),
    ('incorrect carried return denominator', V,
     '      Result.Period_Return := Backtest.Performance.Period_Return (Result.Entry_Equity, Result.Exit_Equity);',
     '      Result.Period_Return := Backtest.Performance.Period_Return\n'
     '        (Capital, Capital + Result.Exit_Equity - Result.Entry_Equity);', (ASSERTION, 'a1 folds')),
    ('excess-profit direction reversed', V,
     '            R.Excess_Profit := Wide (R.Active.Net_Profit) - Wide (R.Passive.Net_Profit);',
     '            R.Excess_Profit := Wide (R.Passive.Net_Profit) - Wide (R.Active.Net_Profit);', (EXECUTION, 'minute_benchmark_fold_excess')),
    # Only the stored value changes; both sides stay correct.
    ('one reported fold excess corrupted', V, '            Item.Folds.Append (R);\n', CORRUPT,
     (EXECUTION, 'minute_benchmark_fold_excess')),
    # The same fault without the engine's checks must reach the driver's own.
    ('one reported fold excess corrupted, engine checks removed', V,
     ['            Item.Folds.Append (R);\n',
      '         if R.Excess_Profit /= Wide (R.Active.Net_Profit) - Wide (R.Passive.Net_Profit) then\n',
      '      if Total_X /= Total_A - Total_P then\n',
      '                 or else Sums.Excess /= Wide (Whole.Excess_Profit)\n'],
     [CORRUPT, '         if False then\n', '      if False then\n', ''],
     (ASSERTION, 'reported fold excess eligibility')),
    ('relative return confused with arithmetic excess', 'backtest/src/market-backtest-intraday-performance-relative.adb',
     '      T.Excess_Return := Ratio (T.Excess_Profit) / Ratio (T.Strategy.Baseline.Equity);',
     '      T.Excess_Return := Ratio (T.Excess_Profit) / Ratio (T.Benchmark.Ending_Equity);', (ASSERTION, 'a3 whole run')),
    ('unavailable fold return converted to zero', V,
     '               else (Available => False));\n            R.Passive_Decided',
     '               else (True, 0.0));\n            R.Passive_Decided', (ASSERTION, 'zero passive fold returns RECOVERS')),
    ('stale-held diagnostics dropped', V, '            Result.Stale_Held := Result.Stale_Held + V.Stale_Held;',
     '            null;', (EXECUTION, 'minute_benchmark_active_fold')),
    ('slippage mismatch admitted', V,
     '        or else A.Slippage /= Settings.Slippage or else A.Model /= Settings.Model',
     '        or else A.Model /= Settings.Model', (ASSERTION, 'zero passive starts minute_benchmark_finance')),
    ('frequency mismatch accepted', V, '      elsif Rate /= Run.Rate then', '      elsif False then',
     (ASSERTION, 'zero passive starts minute_benchmark_frequency')),
    ('publication time mismatch admitted', V,
     '                     if S.Day /= T.Day or else S.Label /= T.Label or else S.Available_At /= T.Available_At then',
     '                     if S.Day /= T.Day or else S.Label /= T.Label then', (ASSERTION, 'zero passive starts minute_benchmark_clock')),
    ('fold retention omitted from admission', V,
     '      Within (Result.Report_Bytes, Bounds.Report_Bytes, "report_bytes");\n', '',
     ('PROGRAM_ERROR', 'accepted minute_benchmark_report_bytes')),
    ('comparison identity omits provenance', V, '      Frame (Hash, Item.Validation);\n', '',
     (GOLDEN, ('comparison',))),
    ('comparison identity omits passive fold evidence', V, '         Frame_Side (Hash, R.Passive);\n', '',
     (GOLDEN, ('comparison',))),
    ('incorrect sensitivity scenario settings', X,
     '      return (Settings with delta Commission => Costs.Commission, Slippage => Costs.Slippage);\n   end Apply;\n'
     '   function Identity',
     '      return (Settings with delta Commission => Costs.Commission);\n   end Apply;\n   function Identity',
     (ASSERTION, 'case d 2')),
    ('passive execution failure swallowed', V,
     '            Item.Financial := new Passive.Result\'(Execute);\n',
     '            begin\n               Item.Financial := new Passive.Result\'(Execute);\n'
     '            exception\n               when Backtest.Costs.Invalid_Execution_Price =>\n'
     '                  Item.Folds.Clear;\n'
     '                  Item.Financial := new Passive.Result\'(Passive.Compare\n'
     '                    (Run.Ledger.all, Input, (Mode => Passive.Cash), Settings, Run.Rate, Rate,\n'
     '                     (Natural (Used.Scheduled), Natural (Used.Slots), (Natural (Used.Evaluations),\n'
     '                      Natural (Used.Sessions), Natural (Used.Pairs))), Profile\'Access, Inspect\'Access));\n'
     '            end;\n', ('PROGRAM_ERROR', 'poisoned passive accepted')),
    ('relative drawdown from absolute drawdowns', 'backtest/src/market-backtest-intraday-performance-relative.adb',
     '                  Loss : constant Integer_Value := Den - X * Q (Peak_B);',
     '                  Loss : constant Integer_Value := (Q (Peak_A) - X) * Y - (Q (Peak_B) - Y) * Y;',
     (ASSERTION, 'case b drawdown')),
    ('fold session count uses the release clock', V, '            R.Sessions := Days_A;',
     '            R.Sessions := R.Last_Evaluation - R.First_Evaluation + 1;', (GOLDEN, ('comparison',))),
    ('passive warm-up counted in fold diagnostics', V,
     '      Skip_Warm_Up (Ledger, Warm, Next_P, Item.Notes.Warm_Up_Missing);\n',
     '      Item.Notes.Warm_Up_Missing := 0;\n', (EXECUTION, 'minute_benchmark_event_order')),
    # A standalone run is one segment, so retiring targets "at each segment"
    # must not apply; retiring after every Settlement pass instead models a
    # pending acquisition lost after its first refusal.
    ('pending target lost after refusal', P,
     '            Deferred (Slot) := E.Outcome = Insufficient_Cash;\n',
     '            Deferred (Slot) := E.Outcome = Insufficient_Cash;\n'
     '            if E.Outcome = Insufficient_Cash and not Data.Segmented then\n'
     '               P.Unresolved := (Present => False);\n            end if;\n', (ASSERTION, 'refused passive target is retried')),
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
                if reason[0] == GOLDEN:
                    if result.returncode != 0:
                        raise NotDetected('golden mutant failed unrelatedly: ' + (message_of(result.stderr) or ''))
                    if result.stdout == golden:
                        raise NotDetected('golden unchanged')
                    detail = 'golden changed and independent ' + identity_detection(*identity(work, result.stdout),
                                                                                      reason[1])
                elif reason[0] == ORACLE:
                    if result.returncode != 0 or result.stdout != golden:
                        raise NotDetected('oracle mutant failed directed checks first: ' +
                                          (message_of(result.stderr) or 'golden'))
                    detail = 'oracle ' + oracle_detection(*oracle(work), reason[1])
                else:
                    detail = 'raised: ' + assertion(result.returncode, result.stderr, reason)
                    if name == REPEATED:
                        # Every generated financial output still matches.
                        oracle_clean(*oracle(work))
                        detail += '; full oracle clean, so financial output does not reveal it'
            except NotDetected as error:
                raise SystemExit(f'{name}: NOT DETECTED ({error})') from error
            print(f'{name}: detected ({detail})', flush=True)
            path.write_text(source)
            invalidate(work, path)
            control()
        print(len(selected), 'mutations detected; clean controls (golden, identity and full oracle) passed')


if __name__ == '__main__':
    main()
