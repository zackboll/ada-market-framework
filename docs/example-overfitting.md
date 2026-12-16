# Synthetic trial families and selection bias

Run `make demo-validation-overfitting`. This [diagnostic](overfitting-diagnostics.md)
uses invented equity in monetary quanta. Read each numerical ratio or
probability divided by 1,000. The first curve is initially treated as a
prespecified hypothesis. Now suppose the same result was highlighted after
100 trials, of which only three histories survive. The inferred variance is
conditional on those three, not necessarily representative of the other 97.
The four adjusted probabilities all saturate at one under this charge.

The first family changes winners and includes median ties. A contrasting
subset has three strongly correlated paths and a constant path with no
Sharpe. Its best mean ranks persist across complements. Neither comparison
models a trader going live or establishes statistical independence.

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Synthetic multiple-testing illustration (docs/example-overfitting.md).
--  No arguments. Returns zero on success, nonzero on a failed check.

with Ada.Text_IO; use Ada.Text_IO;
with GNAT.SHA256;
with Market.Backtest.Money;
with Market.Collection;
with Market.Validation.Statistics.Inference;
with Market.Validation.Statistics.Multiple_Testing;
with Market.Validation.Statistics.Overfitting.CSCV;
with Market.Validation.Statistics.Trials;

procedure Example_Overfitting is
   package S renames Market.Validation.Statistics;
   package T renames S.Trials;
   package I renames S.Inference;
   package M renames S.Multiple_Testing;
   package O renames S.Overfitting;
   package C renames O.CSCV;
   use type S.Performance.Ratio;
   type Curve is array (1 .. 8) of Market.Backtest.Money.Amount;
   Scenario : constant S.Digest := GNAT.SHA256.Digest ("invented eight sessions, no training or fees");
   function Candidate (Index : Positive; Equity : Curve) return T.Trial is
      Values : S.Performance.Observations (1 .. 8);
      ID : constant S.Digest := GNAT.SHA256.Digest (Index'Image);
   begin
      for K in Values'Range loop
         declare
            Day : constant Market.Collection.Date := "2024-01-0" & Character'Val (48 + K);
         begin
            Values (K) := (Day, Day & "T21:00:00Z", Equity (K), False);
         end;
      end loop;
      return (T.Own ("invented"), T.Own ("1"), T.Own ("illustration"), ID, ID, Scenario,
              Scenario, Scenario, Scenario, T.Recorded, T.Sources.To_Holder
                (S.Capture (1_000, "2024-01-01T14:30:00Z", Values, 252, S.Reject_Stale, 8)),
              T.Reports.Empty_Holder);
   end Candidate;
   function Display (X : S.Performance.Metric) return String is
     (if X.Available then Integer (1_000.0 * X.Value)'Image else " unavailable");
   Rows : constant T.Register :=
     [Candidate (1, [1100, 990, 1188, 1188, 1330, 1197, 1556, 1556]),
      Candidate (2, [900, 990, 891, 980, 882, 970, 873, 960]),
      Candidate (3, [750, 625, 750, 1100, 980, 930, 1220, 1250])];
   Budget : constant T.Limits := (100, 8, 32);
   Data : constant T.Family := T.Admit (Rows, T.Historical, 97, T.Absolute_Return, Budget);
   Single : constant T.Family := T.Admit (Rows (1 .. 1), T.Complete, 0, T.Absolute_Return, Budget);
   Before : constant I.Sensitivity := I.Deflate (Single, 1, [1]);
   After : constant I.Sensitivity := I.Deflate (Data, 1, [3, 100]);
   Limits : constant C.Limits := (4, 6, 6, 48, 192, 16);
   Unstable : constant C.Report := C.Run (Data, 4, C.Average, [10_000], Limits);
   Similar : constant T.Family := T.Admit
     ([Rows (1), Candidate (4, [1090, 970, 1150, 1140, 1260, 1120, 1440, 1420]),
       Candidate (5, [1080, 950, 1110, 1090, 1190, 1040, 1320, 1280]),
       Candidate (6, [others => 1000])], T.Subset, 0, T.Absolute_Return, Budget);
   Persistent : constant C.Report := C.Run (Similar, 4, C.Average, [], Limits);
   Pairs : constant O.Dependence := O.Compare (Similar, 0.95, False, (6, 48, 0));
   Tests : constant M.Tests := [(1, M.Approximate_PSR, After.Unadjusted.P_Value),
                                (2, M.Approximate_PSR, I.PSR (Data, 2, 0.0).P_Value),
                                (3, M.Approximate_PSR, I.PSR (Data, 3, 0.0).P_Value)];
begin
   Put_Line ("Synthetic only; ratios and probabilities in thousandths.");
   Put_Line ("Prespecified period Sharpe:" & Display (Before.Unadjusted.Sample.Sharpe) &
             " PSR:" & Display (Before.Cases (1).DSR));
   Put_Line ("Conditional DSR (97 prior results missing), N=3 / 100:" &
             Display (After.Cases (1).DSR) & " /" & Display (After.Cases (2).DSR));
   Put_Line ("Correlations above 0.95:" & Pairs.Above'Image & " constant-path PSR:" &
             Display (I.PSR (Similar, 4, 0.0).Probability));
   for Rule in M.Method loop
      Put_Line (Rule'Image & " adjusted approximate p:" &
                Display (M.Adjust (Tests, 100, Rule, 0.05, 100).Rows (1).Adjusted));
   end loop;
   Put_Line ("Unstable / persistent PBO:" & Display (Unstable.PBO) & " /" & Display (Persistent.PBO));
   Put_Line ("A historical winner is not evidence of live profitability.");
end Example_Overfitting;
```

```text
Synthetic only; ratios and probabilities in thousandths.
Prespecified period Sharpe: 458 PSR: 899
Conditional DSR (97 prior results missing), N=3 / 100: 768 / 366
Correlations above 0.95: 3 constant-path PSR: unavailable
BONFERRONI adjusted approximate p: 1000
HOLM adjusted approximate p: 1000
BH adjusted approximate p: 1000
BY_METHOD adjusted approximate p: 1000
Unstable / persistent PBO: 1000 / 0
A historical winner is not evidence of live profitability.
```
