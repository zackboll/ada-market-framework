# Intraday parameter stability example

This complete program validates two rules on six synthetic minute sessions. Rule 1
trades each session's price change and rule 2 stays in cash. The program describes
the training selections of four completed validations: rolling and expanding windows
with separately funded tests, rolling windows that require a training profit of $1,
and rolling windows on one continuous account.

The filter leaves the middle two folds without a winner. There is then no adjacent
pair and no change rate, and with one eligible candidate there is no runner-up. The
rolling and the continuous runs select the same winners, but the continuous account
starts its later folds with the $95 it has left. See the
[intraday parameter stability guide](intraday-parameter-stability.md).

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Parameter stability of completed rolling, expanding and continuously funded
--  minute validations. Synthetic data only; no external data required.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Continuous.Stability;
with Market.Validation.Intraday.Holdouts.Walk_Forward.Stability;
with Market.Validation.Intraday.Stability;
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

procedure Example_Minute_Stability is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   package St renames Market.Validation.Intraday.Stability;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount;
   use type St.Availability;
   Changes : constant array (1 .. 6) of Integer := [6, 2, -5, 1, 3, -2];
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
               Price : constant Market.Bars.Price := Market.Bars.Price (10 + (if I = 34 then Changes (D) else 0));
            begin
               Visit (Series, Market.Bars.Create ("A", Stamp (D, I), Price, Price, Price, Price,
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
      for D in Changes'Range loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (6, 34), 0, Stamp (6, 35), Market.Replay.Allow_Missing),
                  C.Create ("walk", "UTC", Date (1), Date (6), Spans), [Key ("A")], Read'Access);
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
   package Walk is new Validation.Walk_Forward;
   package Walk_Stability is new Walk.Stability;
   package Live is new Validation.Continuous;
   package Live_Stability is new Live.Stability;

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
      if Self.Active and Clock.Stage = Market.Replay.Evaluation and Minute in "30" | "32" then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if Minute = "30" then 1.0 else 0.0));
      end if;
   end On_Release;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      return R : Rule do
         R.Active := Item = 1;
      end return;
   end Create;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("round-trip"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : constant Objectives := [(Final_Equity, Maximize)];
   Input : constant M.Snapshot := Fixture;
   --  The winner alone, and the training profit of its neighbors against $1.
   Rules : constant St.Policy := (1, (Net_Profit, Maximize), (Monetary, Money.Scale), 0, 0);
   Only_Gains : constant Filters := [Net_Profit => (Maximize, (Monetary, Money.Scale)), others => <>];

   procedure Print (Name : String; R : St.Report) is
   begin
      Put_Line (Name & ": selected" & R.Selected'Image & " of" & R.Scheduled'Image & ", distinct" & R.Distinct'Image &
                ", modal count" & R.Mode_Count'Image & ", longest run" & R.Longest'Image);
      Put_Line ("  changes" & R.Changes'Image & " of" & R.Adjacent'Image &
                (if R.Change_Rate.Available then " adjacent pairs" else " adjacent pairs, no rate"));
      for F of R.Rows loop
         if F.Selected then
            Put_Line ("  fold" & F.Ordinal'Image & " winner" & F.Winner'Image &
                      (if F.Lead.Kind = Monetary then ", lead " & Money.Image (Money.Amount (F.Lead.Amount))
                       else ", no runner-up") & ", held-out " &
                      Money.Image (F.Held_Out.Opening_Equity) & " to " & Money.Image (F.Held_Out.Closing_Equity));
         else
            Put_Line ("  fold" & F.Ordinal'Image & " no eligible candidate");
         end if;
      end loop;
      for I in 1 .. R.Edges.Last_Index loop
         Put_Line ("  " & I'Image & " to" & Integer'Image (I + 1) & " " & R.Edges (I).Status'Image &
                   (if R.Edges (I).Status = St.Comparable
                    then ", steps" & R.Edges (I).Manhattan'Image & ", previous winner now ranks" & R.Edges (I).Rank'Image
                    else ""));
      end loop;
   end Print;

   function Resets (Kind : Market.Validation.Windows.Mode; Filter : Filters) return St.Report is
      R : constant Walk.Result := Walk.Run_Fixed
        (Input, (Kind, 1, 30, 2, 1, 1, 0, 0, Reject), 2, Source, Config, 250, Filter, Goals, Create'Access);
   begin
      return Walk_Stability.Describe (R, Rules).Report;
   end Resets;

   function One_Account return St.Report is
      R : constant Live.Result := Live.Run_Fixed
        (Input, (Rolling, 1, 30, 2, 1, 1, 0, 0, Reject), 2, Source, Config, 250, [others => <>], Goals, Create'Access);
   begin
      return Live_Stability.Describe (R, Rules).Report;
   end One_Account;
begin
   Print ("Rolling", Resets (Rolling, [others => <>]));
   Print ("Expanding", Resets (Expanding, [others => <>]));
   Print ("Rolling, training profit of at least $1", Resets (Rolling, Only_Gains));
   Print ("Rolling, one account", One_Account);
end Example_Minute_Stability;
```

```text
Rolling: selected 4 of 4, distinct 2, modal count 2, longest run 2
  changes 2 of 3 adjacent pairs
  fold 1 winner 1, lead 8.00000000, held-out 100.00000000 to 95.00000000
  fold 2 winner 2, lead 3.00000000, held-out 100.00000000 to 100.00000000
  fold 3 winner 2, lead 4.00000000, held-out 100.00000000 to 100.00000000
  fold 4 winner 1, lead 4.00000000, held-out 100.00000000 to 98.00000000
   1 to 2 COMPARABLE, steps 1, previous winner now ranks 2
   2 to 3 COMPARABLE, steps 0, previous winner now ranks 1
   3 to 4 COMPARABLE, steps 1, previous winner now ranks 2
Expanding: selected 4 of 4, distinct 1, modal count 4, longest run 4
  changes 0 of 3 adjacent pairs
  fold 1 winner 1, lead 8.00000000, held-out 100.00000000 to 95.00000000
  fold 2 winner 1, lead 3.00000000, held-out 100.00000000 to 101.00000000
  fold 3 winner 1, lead 4.00000000, held-out 100.00000000 to 103.00000000
  fold 4 winner 1, lead 7.00000000, held-out 100.00000000 to 98.00000000
   1 to 2 COMPARABLE, steps 0, previous winner now ranks 1
   2 to 3 COMPARABLE, steps 0, previous winner now ranks 1
   3 to 4 COMPARABLE, steps 0, previous winner now ranks 1
Rolling, training profit of at least $1: selected 2 of 4, distinct 1, modal count 2, longest run 1
  changes 0 of 0 adjacent pairs, no rate
  fold 1 winner 1, no runner-up, held-out 100.00000000 to 95.00000000
  fold 2 no eligible candidate
  fold 3 no eligible candidate
  fold 4 winner 1, no runner-up, held-out 100.00000000 to 98.00000000
   1 to 2 GAP
   2 to 3 GAP
   3 to 4 GAP
Rolling, one account: selected 4 of 4, distinct 2, modal count 2, longest run 2
  changes 2 of 3 adjacent pairs
  fold 1 winner 1, lead 8.00000000, held-out 100.00000000 to 95.00000000
  fold 2 winner 2, lead 3.00000000, held-out 95.00000000 to 95.00000000
  fold 3 winner 2, lead 4.00000000, held-out 95.00000000 to 95.00000000
  fold 4 winner 1, lead 4.00000000, held-out 95.00000000 to 93.00000000
   1 to 2 COMPARABLE, steps 1, previous winner now ranks 2
   2 to 3 COMPARABLE, steps 0, previous winner now ranks 1
   3 to 4 COMPARABLE, steps 1, previous winner now ranks 2
```
