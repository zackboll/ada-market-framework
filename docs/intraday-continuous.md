# Continuous intraday validation

This guide carries one funded minute account through a series of held-out tests. The [minute tutorial](tutorial-minute.md)
runs one and compares it with independent tests.

Use [regime attribution](intraday-market-regimes.md) to group the completed
ledger by prior market conditions without resetting funding.

To replay frozen winners under other commission and slippage assumptions, see
[continuous intraday cost sensitivity](intraday-continuous-cost-sensitivity.md).
To compare a completed validation with cash or a passive investment, see
[continuous intraday passive benchmarks](intraday-continuous-benchmarks.md).

Import `market_validation.gpr`. Instantiate [`Market.Validation.Intraday.Holdouts`](api:Market.Validation.Intraday.Holdouts)
with a typed minute sweep, then its `Continuous` child. Use `Run_Fixed` for
absolute shares or `Run_Account` for strategies using feedback. This is an
offline Ada API; there is no command, endpoint, order service or data client.

Unlike [independent tests](intraday-walk-forward.md), each replacement
inherits **one funded portfolio**. Training never does. Every fold sweeps
its scheduled training slice with the original capital, costs and policy.
The same projection, filters, objective order and raw ordinal tie-break
produce the same selection-v2 digest for equivalent training. Earlier tests
can become training only through the plan. No eligible candidate (including
empty and all-excluded grids) raises `Selection_Failure` without a result.
Factories must be fresh, deterministic, parallel-safe and free of outside
information. Keep axes, source and parameter values stable throughout.

Invalid objectives and filter kinds fail before training, using the same
ranking checks as independent holdouts. `Entry_Stats` and `Exit_Stats` retain
cumulative financial and coverage evidence, excluding warm-up. At a handoff
profit and balances carry forward while unresolved targets and refusal flags
clear. Strategy factories receive no replay digest. Only a completed lifetime
contributes its local digest to the unchanged canonical trace.

## Clock and ownership

Use the minute window planner's inclusive source release range. Clipped,
overnight, split and entirely missing represented days count by trading Day.
Drop, Include or Reject applies to short tests. Require zero gap and Step
exactly Testing except in fixed mode, where Step is ignored. Initial training
may finish publishing **at** the first opening. At every live transition,
the final outgoing publication must be strictly earlier than the next opening.
Otherwise opening-first tie ordering would let a retiring strategy act in the
incoming fold. All boundaries are checked before dispatch.

The shared [minute portfolio](intraday-portfolio.md) advances every opening
through publication, including multiple openings for delayed bars. It does not
add lag again. An intent is eligible only at a strictly later opening. Missing
slots precede sales then purchases in canonical order. Commissions and adverse
execution prices affect cash and weighted basis exactly as in standalone runs;
slippage is not deducted again. Only releases produce valuations.

After final publication and Finish, train the next winner. Retire all desired
targets, including fulfilled ones. `Cancelled_At` identifies unresolved exits:
inspect `Fold_At`'s Outgoing slot for the key, actual and desired shares,
original ledger sequence, label, availability and cash refusal. Zero is a real
sale request. Retirement clears deferral flags but never changes cash, shares,
basis, gains, marks or costs. EOF retains outstanding intentions. Even identical
winners start fresh. A failed Start or processing attempt gets failed cleanup;
a failing completed Finish is not retried. No partial ledger is returned.

Warm-up observes immediately preceding history without settlement, valuations
or proposals. Its synthetic account has original capital, no shares or targets,
and only its own released marks. Live callbacks see actual settlement and
closing marks. `Information` and fresh account marks follow local sequence
including warm-up. Carried live marks and decision origins index the uninterrupted
evaluation ledger from one. Compare timestamps, not local sequence numbers,
for freshness. `Fold_Of` maps ledger sequence to fold; add the first test's
source offset to recover source coordinates.

## Evidence and capacity

Results own the journal, boundaries, typed winners and rankings. Borrow the
ledger serially with `Visit_Portfolio`. `Describe` reconciles integral USD
coefficients (eight places), activity and costs; it uses the existing intraday
performance engine on all releases and separately on session ends. Drawdown
can cross a replacement. Fold return divides equity change by actual entry
equity and is absent at zero. No averaging of Sharpe, drawdown or CAGR; the
engine's undefined-return and annualization rules apply unchanged.

For width W, raw grid N and F folds reserve F*N candidates, F*(N+1)
simulations and the same retained rows. Each fold charges W times each of:
training releases (including source history) times max(1,N), isolated warm-up
releases, and live releases. Include missing slots. Their sum must fit the
per-fold and cumulative limits. Reserve one valuation per live release and
2*live slots + W*(3*F-1) records for cells, possible opening events, two
boundary states per fold and possible cancellations. Parallel policy must
fit one training slice before dispatch; workers are bounded by capacity,
request and admitted candidates. `Workload` returns reservations and per-fold
maxima, not byte limits. The planner scans once. Training histories are sliced
as scheduled; expanding training can be quadratic in days. Retention scales
with live slots, boundary positions and rankings, not per-candidate journals.

`Write_Trace` streams decimal length, colon and bytes. The
`market-continuous-minute-trace-v1` envelope binds policy, ordered lifecycles,
selections, configurations, ordinals and cancellation origins by instrument
slot, followed by `market-portfolio-minute-segmented-v1` with canonical keys,
replay digest, financial settings, events, intentions and marks. `Trace_ID`
hashes those bytes. `Identity` also binds the admitted source and effective
plan under `market-validation-minute-continuous-v1`. Neither timing, worker
count nor spare capacity enters the hashes. Training identities exclude later
observations. Selection bias, revised historical data, survivorship and the
limitations of full-fill opening execution remain research risks.

## Session statistics

To resample the held-out trading sessions of a completed result, capture it with
the `Sources` child described in
[session statistics](intraday-statistical-robustness.md). It reads this ledger
and runs nothing.

## Parameter stability

The `Stability` child compares the training selections of successive folds and keeps
each fold's actual entry and exit state. See
[intraday parameter stability](intraday-parameter-stability.md).

## Compiled example

Run `make demo-validation-minute-continuous`. The second independent account
cannot buy ten shares at $11. The uninterrupted account owns them already.

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Synthetic intraday walk-forward validation. No external data required.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Walk_Forward;
with Market.Validation.Intraday.Holdouts.Continuous;
with Market.Validation.Windows;
with Market.Replay.Intraday;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Strategies.Intraday;
with Market.Storage;
with Market.Bars;

procedure Example_Minute_Continuous is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount;
   function Date (D : Positive) return String is ("2024-01-0" & D'Image (2 .. 2));
   function Stamp (D, I : Positive) return Market.Collection.Timestamp is
     (Date (D) & "T14:" & I'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Date (1)));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      D : constant Positive := Positive'Value (First (9 .. 10));
      Sent : Natural := 0;
   begin
      for I in 30 .. 34 loop
         if Stamp (D, I) >= First and then Stamp (D, I) <= Last then
            declare
               Opening : constant Market.Bars.Price := (if D = 3 then 11.0 else 10.0);
               Closing : constant Market.Bars.Price :=
                 (if I /= 34 then Opening elsif D = 3 then 12.10 else 11.0);
            begin
               Visit (Series, Market.Bars.Create ("A", Stamp (D, I), Opening, Closing, Opening, Closing,
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   function Fixture return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
   begin
      for D in 1 .. 3 loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (3, 34), 0, Stamp (3, 35), Market.Replay.Allow_Missing),
                  C.Create ("continuous", "UTC", Date (1), Date (3), Spans), [Key ("A")], Read'Access);
      end return;
   end Fixture;

   function Shape (Size : Natural) return O.Extents is ([Size]);
   function Field (Size : Natural; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "rule" else Index'Image);
   function Build (Size : Natural; Indices : O.Coordinates) return Positive is (Indices (1));
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (True);
   package Sweep is new O.Intraday_Sweeps (Positive, Natural, Shape, Field, Build, Encode, Admit);
   package Validation is new V.Holdouts (Sweep);
   package Live is new Validation.Continuous;
   package Walk is new Validation.Walk_Forward;

   type Rule is limited new S.Intraday.Strategy with record
      Active : Boolean;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
      Minute : constant String := Clock.Label (15 .. 16);
   begin
      if Self.Active and Clock.Stage = Market.Replay.Evaluation and Minute in "30" | "34" then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if Minute = "30" then 10.0 else 0.0));
      end if;
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      return R : Rule do
         R.Active := Item = 1;
      end return;
   end Create;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("ownership"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : constant Objectives := [(Final_Equity, Maximize)];
   Input : constant M.Snapshot := Fixture;
   Split : constant Configuration := (Rolling, 1, 15, 1, 1, 1, 0, 0, Reject);
   R : constant Live.Result := Live.Run_Fixed
     (Input, Split, 2, Source, Config, 250, [others => <>], Goals, Create'Access);
   Stats : constant Live.Summary := Live.Describe (R);
   Independent : constant Walk.Result := Walk.Run_Fixed
     (Input, Split, 2, Source, Config, 250, [others => <>], Goals, Create'Access);
   procedure Compare (Evidence : Validation.Report) is
   begin
      pragma Assert (Evidence.Selection_ID = Live.Fold_At (R, 2).Selection_ID);
      Put_Line ("Independent second exit " & Money.Image (Evidence.Result.Testing.Report.Final.Equity));
   end Compare;
   procedure Inspect (Ledger : P.Result) is
   begin
      Put_Line ("Buys" & P.Summary (Ledger).Buys'Image & ", sells" & P.Summary (Ledger).Sells'Image);
   end Inspect;
begin
   for I in 1 .. Live.Count (R) loop
      declare
         F : constant Live.Fold := Live.Fold_At (R, I);
      begin
         Put_Line ("Winner" & F.Winner.Ordinal'Image & ", entry basis " & Money.Image (F.Opening.Basis) &
                   ", exit " & Money.Image (F.Closing.Equity));
      end;
   end loop;
   Live.Visit_Portfolio (R, Inspect'Access);
   Put_Line ("Retired" & Live.Cancellations (R)'Image & ", continuous profit " &
             Money.Image (Stats.Performance.Releases.Net_Profit));
   Walk.Visit (Independent, 2, Compare'Access);
end Example_Minute_Continuous;
```

```text
Winner 1, entry basis 0.00000000, exit 110.00000000
Winner 1, entry basis 100.00000000, exit 121.00000000
Buys 1, sells 0
Retired 1, continuous profit 21.00000000
Independent second exit 100.00000000
```
