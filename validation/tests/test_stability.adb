--  SPDX-License-Identifier: Apache-2.0
--  Synthetic independent resets and coordinate tests. No arguments, nonzero
--  on failure. See docs/parameter-stability.md.

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Continuous_Data;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Continuous;
with Market.Validation.Stability;
with Market.Validation.Walk_Forward;
with Market.Validation.Windows;

procedure Test_Stability is
   package V renames Market.Validation;
   package W renames V.Windows;
   package P renames Market.Backtest.Portfolios;
   package M renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package R renames Market.Replay;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   use type M.Amount, A.Value_Kind, A.Money_Difference;
   type Grid is array (1 .. 4) of Positive;
   function Shape (Values : Grid) return O.Extents is ([2, 2]);
   function Field (Values : Grid; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "axis" & Axis'Image else Index'Image);
   function Decode (Values : Grid; Index : O.Coordinates) return Positive is
     (Values ((Index (1) - 1) * 2 + Index (2)));
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (Item /= 4);
   package Sweep is new O.Sweeps (Positive, Grid, Shape, Field, Decode, Encode, Admit);
   package Reset is new V.Walk_Forward (Sweep);
   package C is new V.Continuous (Sweep);
   package St is new V.Stability (Sweep, Reset, C);
   use type St.Availability, St.Wide;

   type Rule is limited new S.Strategy with record
      Shares : Positive;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Rule; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure On_Release (Self : in out Rule; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      S.Set_Target (Decisions, 1, R.Key_At (Batch, 1), S.Target_Quantity (Self.Shares));
   end On_Release;

   protected Calls is
      procedure Increment;
      function Count return Natural;
   private
      N : Natural := 0;
   end Calls;
   protected body Calls is
      procedure Increment is
      begin
         N := N + 1;
      end Increment;
      function Count return Natural is (N);
   end Calls;
   function Create (Item : Positive; Settings : P.Configuration) return S.Strategy'Class is
   begin
      Calls.Increment;
      return Rule'(S.Strategy with Shares => Item);
   end Create;

   Input : R.Snapshot;
   Opens : Market.Backtest.Execution_Schedule (1 .. 10);
   Data : Continuous_Data.Quotes (1 .. 10, 1 .. 1) := [others => [others => (10.0, 10.0)]];
   Original : constant Grid := [1, 2, 3, 4];
   Policy : constant St.Policy := (3, (A.Net_Profit, A.Maximize), (A.Monetary, M.Parse ("2")), 1, 2);
   Budget : constant St.Limits := (4, 16, 12, 0, 3);
   function Run (Values : Grid; Bound : M.Amount; Parallel : Boolean := False; Single : Boolean := False)
                 return Reset.Result is
     (Reset.Run_Fixed
        (Input, Opens, ((if Single then W.Fixed_Holdout else W.Rolling), 1, 10, 2, 2, 2, 0, 0, W.Reject),
         Values, (To_Unbounded_String ("test"), To_Unbounded_String ("1"), To_Unbounded_String ("exclude4")),
         (M.Parse ("100"), 5.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252),
         [A.Net_Profit => (A.Maximize, (A.Monetary, Bound)), others => <>], [(A.Net_Profit, A.Maximize)],
         (4, 20, 40, 20), Create'Access, (if Parallel then O.Parallel (2) else O.Sequential)));
   function Analyze (Values : Grid; Bound : M.Amount; Parallel : Boolean := False; Single : Boolean := False)
                     return St.Report is
      Item : constant Reset.Result := Run (Values, Bound, Parallel, Single);
      Before : constant Natural := Calls.Count;
   begin
      return Output : constant St.Report := St.Describe (Item, Policy, Budget) do
         pragma Assert (Calls.Count = Before);
      end return;
   end Analyze;
begin
   --  Two-session training P&L is exactly shares * (last close - 10).
   Data (2, 1).Close := 12.0;
   Data (4, 1).Close := 9.0;
   Data (6, 1).Close := 11.0;
   Data (8, 1).Close := 10.0;
   Continuous_Data.Generate (Input, Opens, Data);
   declare
      H : constant St.Report := Analyze (Original, 0);
      Smaller : constant St.Report := Analyze (Original, M.Parse ("2"));
      Changed : constant St.Report := Analyze ([1, 2, 5, 4], 0, Single => True);
      Permuted : constant St.Report := Analyze ([3, 2, 1, 4], 0, Single => True);
      All_Rows : constant St.Report := Analyze (Original, -M.Parse ("10"));
      function Pair (Other : St.Report) return St.Transition is
        (St.Compare (H.Rows (1).Ranking, Other.Rows (1).Ranking, 2, 8));
      F : St.Fold renames H.Rows (1);
      T : constant St.Transition := St.Compare (F.Ranking, All_Rows.Rows (2).Ranking, 1, 8);
      Filtered : constant St.Transition := St.Compare (All_Rows.Rows (2).Ranking, Smaller.Rows (3).Ranking, 3, 8);
      Axis : constant St.Value_Count := St.Frequency_At (H, 1, 1, 2);
   begin
      pragma Assert (H.ID = Analyze (Original, 0, Parallel => True).ID);
      pragma Assert (H.Selected = 3 and H.Missing = 1 and not H.Rows (2).Selected and
                       H.Longest = 1 and H.Adjacent = 1 and H.Changes = 1, "selection gap");
      pragma Assert (H.Distinct = 2 and H.Mode_Count = 2 and H.Rows (4).Tied = 3);
      pragma Assert (Changed.Scheduled = 1 and not Changed.Change_Rate.Available);
      pragma Assert (Pair (Changed).Status = St.Incompatible and Pair (Changed).Changed and
                       not Pair (Changed).Jaccard.Available, "incompatible grids");
      pragma Assert (Pair (Permuted).Status = St.Incompatible and not Pair (Permuted).Changed);
      pragma Assert (F.Winner.Ordinal = 3 and F.Winner.Settings = 3 and F.Profit = -M.Parse ("3"), "training only winners");
      pragma Assert (F.Local.Meeting = 1 and F.Local.Potential = 2 and F.Local.Executed = 1 and
                       F.Local.Maximum_Adverse.Amount = 400_000_000 and F.Gap.Amount = 200_000_000,
                     "excluded neighbor");
      pragma Assert (not F.Plane.Element.Data (2, 2).Executed and F.Line.Element.Length = 2);
      pragma Assert (Axis.Selections = 3 and Axis.Matches = 2 and Axis.Endpoints = 3);
      pragma Assert (Smaller.Rows (1).Top.Last_Index = 3 and Smaller.Rows (3).Top.Last_Index = 2);
      pragma Assert (T.Status = St.Comparable and T.Overlap = 0 and T.Shared = 3 and T.Rank = 3);
      pragma Assert (Filtered.Rank = 0 and Filtered.Decision.Rejected (A.Net_Profit) and
                       Filtered.Overlap = 2 and Filtered.Shared = 2);
      declare
         Input_Run : constant Reset.Result := Run (Original, 0);
         Bad : St.Limits := Budget;
         Probe : St.Policy := Policy;
      begin
         Probe.Threshold.Amount := Probe.Threshold.Amount + 1;
         pragma Assert (St.Describe (Input_Run, Probe, Budget).Rows (1).Local.Meeting = 0);
         Probe.Target.Name := A.Sharpe;
         Probe.Threshold := (A.Approximate, 0.0);
         pragma Assert (St.Describe (Input_Run, Probe, Budget).Rows (4).Local.Center_Cell.Value.Kind = A.Absent);
         for I in 1 .. 2 loop
            Bad := Budget;
            if I = 1 then
               Bad.Candidates := 15;
            else
               Bad.Queries := 11;
            end if;
            begin
               declare
                  Rejected : constant St.Report := St.Describe (Input_Run, Policy, Bad);
               begin
                  raise Program_Error with Rejected.ID;
               end;
            exception
               when V.Limit_Exceeded => null;
            end;
         end loop;
      end;
   end;
   Ada.Text_IO.Put_Line ("Synthetic stability: exact training, gaps, compatibility, ownership and admission passed");
end Test_Stability;
