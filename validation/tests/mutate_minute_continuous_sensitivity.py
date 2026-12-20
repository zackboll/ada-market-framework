# SPDX-License-Identifier: Apache-2.0
"""VALIDATION-012 mutation campaign: each single edit must compile and fail
for its named reason (an assertion message, a golden or an oracle mismatch).
Every anchor must occur exactly once; clean controls run before and after.
"""
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
S = 'validation/src/market-validation-intraday-holdouts-continuous-sensitivity.adb'
C = 'validation/src/market-validation-intraday-holdouts-continuous.adb'
P = 'backtest/src/market-backtest-intraday-portfolios.adb'
K = 'backtest/src/market-backtest-costs.adb'
X = 'validation/src/market-validation-sensitivity-scenarios.adb'
GOLDEN = 'golden'
ORACLE = 'oracle'
FAULTS = [
    ('retraining a stressed scenario', S,
     '(Input, Split, Values, Effective (I), Rate, Rules, By, Cap, Policy, null, Fixed, Aware,\n                        Original.Frozen, Measure));',
     '(Input, Split, Values, Effective (I), Rate, Rules, By, Cap, Policy, Train, Fixed, Aware,\n                        null, Measure));',
     'scenario=1 phase=evidence unshared_schedule'),
    ('rerunning the baseline', S, '                  if I /= Base then\n', '                  if True then\n',
     'factory accounting'),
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
    ('reused account state', P, 'Stats.Final := Initial (Data.Settings.Starting_Capital);',
     'Stats.Final := Initial (Data.Settings.Starting_Capital); if Data.Settings.Commission.Fixed > 0 then '
     'Stats.Final.Cash := Stats.Final.Cash + 1; end if;', 'scenario=1 phase=stress fold 1 SETTLEMENT'),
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
    ('scenario ignored in admission', S, '      R.Lifecycles := Mul (F, S);', '      R.Lifecycles := F;', 'reservation'),
    ('premature replay identity', P, 'Capture (True);', 'Capture (True, M.Digest (Input.all));', 'entry digest'),
    ('scenario evidence omitted from identity', S, '                        Frame (Hash, Item.Data (I).Summary.ID);\n',
     '', GOLDEN),
    ('costs omitted from scenario identity', S,
     '      Frame (Hash, Backtest.Money.Image (Effective.Commission.Fixed));\n', '', GOLDEN),
    ('later scenario failure swallowed', S,
     '            when Fault : others =>\n               raise Scenario_Failure with Label & " cause="',
     '            when Fault : others =>\n               if Phase = Stress_Run then return; end if;\n'
     '               raise Scenario_Failure with Label & " cause="', 'failure diagnostic'),
]

BIN = 'build/bin/test_minute_continuous_sensitivity'


def build(work):
    subprocess.run(['gprbuild', '-q', '-p', '-m2', '-j8', '-P', 'validation/tests/minute_continuous_sensitivity_tests.gpr',
                    '-cargs:Ada', '-O0', '-gnata', '-gnato'], cwd=work, check=True)
    return subprocess.run([work / BIN], cwd=work, capture_output=True, text=True, timeout=300)


def oracle(work, count=300):
    return subprocess.run(['python3', '-B', 'validation/tests/minute_continuous_sensitivity_oracle.py', work / BIN,
                           str(count)], cwd=work, capture_output=True, text=True, timeout=600)


def invalidate(work, path):
    for obj in [*(work / 'build/obj').rglob(path.stem + '.o'), *(work / 'build/lib').glob('*.a')]:
        obj.unlink()
    (work / BIN).unlink(missing_ok=True)


def main():
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        for name in ('src', 'gpr', 'storage', 'sync', 'replay', 'strategies', 'backtest', 'optimization',
                     'validation', 'indicators', 'filesystem'):
            shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns('build', '*.db'))
        golden = (work / 'validation/tests/minute_continuous_sensitivity_golden.txt').read_text()

        def control():
            run = build(work)
            run.check_returncode()
            assert run.stdout == golden, 'clean control output'

        # Validate every anchor before spending time on builds.
        for name, unit, old, _, _ in FAULTS:
            count = (work / unit).read_text().count(old)
            assert count == 1, (name, count)
        assert len(FAULTS) >= 20
        control()
        for name, unit, old, new, reason in FAULTS:
            path = work / unit
            source = path.read_text()
            path.write_text(source.replace(old, new, 1))
            invalidate(work, path)
            result = build(work)
            if reason == GOLDEN:
                # The program still passes its own assertions; the recorded
                # golden and the independent Python identity reconstruction fail.
                assert result.returncode == 0, (name, result.stderr)
                assert result.stdout != golden, name
                (work / 'build/mutant.out').write_text(result.stdout)
                rebuilt = subprocess.run(['python3', '-B', 'validation/tests/minute_continuous_sensitivity_identity.py',
                                          work / 'build/mutant.out'], cwd=work, capture_output=True, text=True)
                assert rebuilt.returncode != 0 and 'identity' in rebuilt.stderr, (name, rebuilt.stderr)
                detail = 'golden and independent identity reconstruction mismatch'
            elif reason == ORACLE:
                assert result.returncode == 0, (name, result.stderr)
                checked = oracle(work)
                assert checked.returncode != 0 and 'exact' in checked.stderr, (name, checked.stderr[-400:])
                detail = 'oracle mismatch'
            else:
                detail = result.stderr.strip().splitlines()[-1] if result.stderr.strip() else ''
                message = detail.split(' : ', 1)[1] if ' : ' in detail else ''
                assert result.returncode != 0 and (message == reason or message.startswith(reason + ' ')
                                                   or message.endswith(' ' + reason)
                                                   or message.startswith(reason + ':')), (name, reason, detail)
            print(f'{name}: detected ({detail})', flush=True)
            path.write_text(source)
            invalidate(work, path)
            control()
        print(len(FAULTS), 'mutations detected; clean controls passed')


if __name__ == '__main__':
    main()
