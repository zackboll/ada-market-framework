# SPDX-License-Identifier: Apache-2.0
"""VALIDATION-012 mutation campaign.

Each fault (one or more edits) must compile and be detected for its named
reason, as judged by minute_continuous_sensitivity_detection: the exact
assertion or failure message; a changed golden plus a structured identity
result naming exactly the expected identity disagreements; or an actual
exact-value oracle discrepancy (case, field, expected, observed) in the
intended campaign, with both complete campaigns present once, every record
structurally valid and at least 1,000 validated executions per campaign.
Timeouts, build failures, invalid evidence and unrelated failures abort the
campaign. Every anchor must occur exactly once. Before the campaign and after
every fault, a clean control checks the golden, the identity reconstruction
and the identical full oracle. Usage: [NAME_SUBSTRING ...] restricts the
faults run.
"""
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from minute_continuous_sensitivity_detection import (  # noqa: E402
    NotDetected, assertion, identity_clean, identity_detection, message_of, oracle_clean, oracle_detection)

ROOT = Path(__file__).resolve().parents[2]
S = 'validation/src/market-validation-intraday-holdouts-continuous-sensitivity.adb'
C = 'validation/src/market-validation-intraday-holdouts-continuous.adb'
P = 'backtest/src/market-backtest-intraday-portfolios.adb'
K = 'backtest/src/market-backtest-costs.adb'
X = 'validation/src/market-validation-sensitivity-scenarios.adb'
A = 'validation/src/market-validation-intraday-holdouts-continuous-sensitivity-analysis.adb'
GOLDEN = 'golden'
# Golden-only faults name the exact identities whose reconstruction must disagree.
GOLDEN_EXPERIMENT = (GOLDEN, ('experiment',))
GOLDEN_SCENARIOS = (GOLDEN, ('scenario 1', 'scenario 2', 'scenario 3'))
ORACLE = 'oracle'
# Judged by the supplemental two-instrument account-aware campaign.
ORACLE_V2 = 'oracle-v2'
FAULTS = [
    ('retraining a stressed scenario', S,
     '(Input, Split, Values, Effective (I), Rate, Rules, By, Cap, Policy, null, Fixed, Aware,\n                        Original.Frozen, Measure));',
     '(Input, Split, Values, Effective (I), Rate, Rules, By, Cap, Policy, Train, Fixed, Aware,\n                        null, Measure));',
     'scenario=1 phase=evidence unshared_schedule'),
    # The rerun replaces the result that carried baseline training, so the
    # per-result workload no longer reconciles (training charged zero times).
    ('rerunning the baseline', S, '                  if I /= Base then\n', '                  if True then\n',
     'scenario=2 phase=evidence unreconciled_workload'),
    ('wrong baseline ordinal', S, 'Base : constant Positive := Scenarios.Baseline_Of (Costs);',
     'Base : constant Positive := 1;', 'baseline ordinal'),
    # Wrong frozen winner: the schedule stores the ranking's last eligible
    # row, not its first. The ranking-reversal control then picks the
    # inactive candidate under zero costs.
    ('wrong frozen winner', C, 'Sweep.Candidate_At (E, A.Ordinal_At (Ranked, 1)),',
     'Sweep.Candidate_At (E, A.Ordinal_At (Ranked, A.Count (Ranked))),', 'baseline identity'),
    ('baseline costs in stress', S, '(Input, Split, Values, Effective (I), Rate,',
     '(Input, Split, Values, Effective (Base), Rate,', 'expensive fixed'),
    ('intraday apply drops slippage', X,
     'Costs : constant Policy := Item.Data (Ordinal).Costs;\n   begin\n      return (Settings with delta Commission => Costs.Commission, Slippage => Costs.Slippage);\n   end Apply;\n   function Identity',
     'Costs : constant Policy := Item.Data (Ordinal).Costs;\n   begin\n      return (Settings with delta Commission => Costs.Commission);\n   end Apply;\n   function Identity',
     'expensive slippage'),
]
FAULTS += [
    # Genuine cross-scenario contamination: package state survives between
    # funded ledgers. Training clears it, so each baseline is clean; every
    # stress run's account feedback then shows the final cash of the previous
    # scenario instead of its own. Case C's cash-dependent sizing in scenario
    # 3 ($6) sees scenario 1's $72 and buys three shares instead of two.
    ('reused account state (cross-scenario contamination)', P,
     ['   Absent : constant Strategies.Quantity := -1.0;\n',
      '                           Account.Ledger := Stats.Final;\n',
      '                        Stats.Net_Profit := Stats.Final.Equity - Data.Settings.Starting_Capital;\n',
      '            Data.Segmented := Segmented;\n'],
     ['   Absent : constant Strategies.Quantity := -1.0;\n   Leaked : Money.Amount := 0;\n',
      '                           Account.Ledger := Stats.Final;\n'
      '                           if Segmented and Leaked > 0 then Account.Ledger.Cash := Leaked; end if;\n',
      '                        Stats.Net_Profit := Stats.Final.Equity - Data.Settings.Starting_Capital;\n'
      '                        if Segmented then Leaked := Stats.Final.Cash; end if;\n',
      '            Data.Segmented := Segmented;\n            if not Segmented then Leaked := 0; end if;\n'],
     'case c scenario'),
    # Later stress failure swallowed: the failure must occur only after the
    # baseline and scenario 1 completed, in scenario 3's second fold.
    ('later scenario failure swallowed', S,
     '            when Fault : Backtest.Execution_Failure =>\n',
     '            when Fault : Backtest.Execution_Failure =>\n'
     '               if Phase = Stress_Run and then Active = S and then Active /= Base then return; end if;\n',
     'unexpected success LATER_CONSTRUCTION'),
]
FAULTS += [
    ('capital reset at boundary', P, 'Capture (True);',
     'if I > 1 then Stats.Final := Initial (Settings.Starting_Capital); end if; Capture (True);', 'scenario=2 phase=baseline boundary fold 2'),
    ('lost carried basis', P, 'P.Desired := (Present => False);', 'P.Basis := 0; P.Desired := (Present => False);',
     'scenario=2 phase=baseline boundary fold 2'),
    ('lost closing mark', P, 'Capture (True);',
     'if I > 1 then Data.Cells (Released, 1).Origin := 0; end if; Capture (True);', 'scenario=2 phase=baseline boundary fold 2'),
    ('retained retired target', P,
     '                     P.Unresolved := (Present => False);\n                  end loop;',
     '                     null;\n                  end loop;', 'scenario=2 phase=baseline boundary fold 2'),
    ('retained refusal flag', P, '                  Deferred := [others => False];', '                  null;',
     'account failure: scenario=2 phase=baseline boundary fold 2'),
    ('fixed fee doubled', K, 'return Policy.Fixed + Whole + (if Up then 1 else 0);',
     'return 2 * Policy.Fixed + Whole + (if Up then 1 else 0);', 'account baseline identity'),
    ('proportional fee truncated', K,
     'Up : constant Boolean := Tail > BPS / 2 or else (Tail = BPS / 2 and Whole rem 2 = 1);',
     'Up : constant Boolean := False;', ORACLE),
    ('slippage double-counted', P, 'Flow := (if Direction = Buy then -E.Notional else E.Notional) - E.Fee;',
     'Flow := (if Direction = Buy then -E.Notional else E.Notional) - E.Fee - E.Slip;',
     'account failure: scenario=2 phase=baseline fold 1 SETTLEMENT'),
    ('missing observation as zero', P,
     '            elsif N > 1 then\n               C.Origin := Data.Cells (N - 1, Slot).Origin;',
     '            elsif N > 1 and False then\n               C.Origin := Data.Cells (N - 1, Slot).Origin;',
     'scenario=2 phase=baseline fold 2 SETTLEMENT'),
    ('release versus session drawdown', S,
     'Delta_Of (Exact (L.Releases.Maximum_Drawdown.Magnitude), Exact (R.Releases.Maximum_Drawdown.Magnitude)),',
     'Delta_Of (Exact (L.Sessions.Maximum_Drawdown.Magnitude), Exact (R.Sessions.Maximum_Drawdown.Magnitude)),',
     'release drawdown change'),
    ('difference direction', S,
     'function Delta_Of (Left, Right : Backtest.Money.Amount) return Exact_Change is (Wide (Left) - Wide (Right));',
     'function Delta_Of (Left, Right : Backtest.Money.Amount) return Exact_Change is (Wide (Right) - Wide (Left));',
     'difference direction'),
    ('unavailable metric as zero', S,
     '(if Left.Available and Right.Available then (True, Left.Value - Right.Value) else (Available => False));',
     '(if Left.Available and Right.Available then (True, Left.Value - Right.Value) else (True, 0.0));',
     'unavailable metric'),
    # Now caught by the driver's own reconciliation of per-result workload
    # (S F lifecycles reported) before the test's reservation assertion.
    ('scenario ignored in admission', S, '      R.Lifecycles := Mul (F, S);', '      R.Lifecycles := F;',
     'scenario=2 phase=evidence unreconciled_workload'),
    ('premature replay identity', P, 'Capture (True);', 'Capture (True, M.Digest (Input.all));', 'entry digest'),
    ('scenario evidence omitted from identity', S, '                        Frame (Hash, Item.Data (I).Summary.ID);\n',
     '', GOLDEN_EXPERIMENT),
    ('costs omitted from scenario identity', S,
     '      Frame (Hash, Backtest.Money.Image (Effective.Commission.Fixed));\n', '', GOLDEN_SCENARIOS),
]

FAULTS += [
    # R1: stress results charged zero live work (the pre-R1 defect).
    ('stress workload omitted', C,
     'Used : constant Ceilings := Admit (Input, Geometry, Schedule, Cap, Settings, N, Policy, Frozen = null);',
     "Used : constant Ceilings := (if Frozen = null then Admit (Input, Geometry, Schedule, Cap, Settings, N, "
     "Policy) else (Per_Fold => (others => 0), others => 0));",
     'scenario=1 phase=evidence unreconciled_workload'),
    # R1: stress results charged as if they had trained.
    ('stress training charged', C,
     'Raw : constant Natural := (if Training then N else 0);', 'Raw : constant Natural := N;',
     'scenario=1 phase=evidence unreconciled_workload'),
    # R1: singleton and out-of-range ordinals no longer validated.
    ('adjacent ordinal unchecked', A, '            if X > Total then\n', '            if False then\n',
     'adjacent diagnostic: market-validation-intraday-holdouts-continuous-sensitivity-analysis.adb:96 index check failed'),
    ('adjacent length unchecked', A, '      if Ordered\'Length > Total then\n', '      if False then\n',
     'adjacent diagnostic: minute_cost_adjacent_repeated'),
    # R1: alignment pair budget not checked before copying.
    ('alignment pairs unchecked', A, '             Long_Long_Integer (Limits.Pairs)\n', '             Long_Long_Integer\'Last\n',
     'alignment diagnostic: minute comparison rows'),
    # R1 oracle v2: purchases processed before sales at one opening.
    ('purchases before sales', P, 'type Pass_Kind is (Gap, Sale, Purchase);', 'type Pass_Kind is (Gap, Purchase, Sale);',
     ORACLE_V2),
]

BIN = 'build/bin/test_minute_continuous_sensitivity'
TIMEOUT = 300


def edits(old, new):
    """Normalize a fault to parallel lists of anchors and replacements."""
    return ([old], [new]) if isinstance(old, str) else (old, new)


def build(work):
    """Compile; a build failure is never a detection (CalledProcessError propagates)."""
    subprocess.run(['gprbuild', '-q', '-p', '-m2', '-j8', '-P', 'validation/tests/minute_continuous_sensitivity_tests.gpr',
                    '-cargs:Ada', '-O0', '-gnata', '-gnato'], cwd=work, check=True)
    # A timeout raises TimeoutExpired and aborts the campaign: never a detection.
    return subprocess.run([work / BIN], cwd=work, capture_output=True, text=True, timeout=TIMEOUT)


def checked(command, work, timeout):
    """(return code or 'timeout', stdout, stderr); the classifier rejects a timeout, never a detection."""
    try:
        run = subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return 'timeout', '', ''
    return run.returncode, run.stdout, run.stderr


def oracle(work):
    """The complete deterministic campaign: 700 v1 cases plus the 400-case v2 supplement."""
    return checked(['python3', '-B', 'validation/tests/minute_continuous_sensitivity_oracle.py', work / BIN,
                    '700', '400'], work, 600)


def invalidate(work, path):
    for obj in [*(work / 'build/obj').rglob(path.stem + '.o'), *(work / 'build/lib').glob('*.a')]:
        obj.unlink()
    (work / BIN).unlink(missing_ok=True)


def identity(work, stdout):
    (work / 'build/mutant.out').write_text(stdout)
    return checked(['python3', '-B', 'validation/tests/minute_continuous_sensitivity_identity.py',
                    work / 'build/mutant.out'], work, 60)


def main():
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        for name in ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization',
                     'validation', 'indicators', 'filesystem'):
            shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
        golden = (work / 'validation/tests/minute_continuous_sensitivity_golden.txt').read_text()

        def control():
            """Clean source: golden, identity reconstruction and the identical full oracle."""
            run = build(work)
            run.check_returncode()
            assert run.stdout == golden, 'clean control output'
            identity_clean(*identity(work, run.stdout))
            code, stdout, _ = oracle(work)
            records = oracle_clean(code, stdout)
            return ', '.join(f"{r['campaign']} {r['executions']} validated executions {r['exact']} exact "
                             f"{r['ratios']} ratios" for r in records)

        # Validate every anchor before spending time on builds.
        names = set()
        for name, unit, old, new, _ in FAULTS:
            assert name not in names, name
            names.add(name)
            olds, news = edits(old, new)
            assert len(olds) == len(news), name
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
                    # The program passes its own assertions; the recorded golden
                    # changes and the independent reconstruction, over
                    # well-formed records, names exactly the expected identities.
                    if result.returncode != 0:
                        raise NotDetected('golden mutant failed unrelatedly: ' + (message_of(result.stderr) or ''))
                    if result.stdout == golden:
                        raise NotDetected('golden unchanged')
                    detail = 'golden changed and independent ' + identity_detection(*identity(work, result.stdout),
                                                                                      reason[1])
                elif reason in (ORACLE, ORACLE_V2):
                    if result.returncode != 0 or result.stdout != golden:
                        raise NotDetected('oracle mutant failed directed checks first: ' +
                                          (message_of(result.stderr) or 'golden'))
                    code, stdout, _ = oracle(work)
                    campaign = 'v2' if reason == ORACLE_V2 else 'v1'
                    detail = f'oracle {campaign} ' + oracle_detection(code, stdout, campaign)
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
