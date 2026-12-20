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
