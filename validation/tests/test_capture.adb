--  SPDX-License-Identifier: Apache-2.0
--  Test optional sequential capture (overfitting-diagnostics.md). Optional
--  session count profiles synthetic sweeps. Assertion failures exit nonzero.

with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Optimization;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Statistics.Trials.From_Sweeps;
with Market.Validation.Statistics.Overfitting.CSCV;
with Optimization_Allocation;
with Optimization_Data;

procedure Test_Capture is
   package A renames Optimization_Allocation;
   package W renames A.Sweep;
   package S renames Market.Validation.Statistics;
   package T renames S.Trials;
   package C renames S.Overfitting.CSCV;
   package P renames Market.Backtest.Portfolios;
   package G renames Market.Strategies;
   package O renames Market.Optimization;
   package Import is new T.From_Sweeps (W);
   use type T.Status, Market.Backtest.Money.Amount;
   type Flat is new G.Strategy with null record;
   overriding procedure Start (Self : in out Flat) is null;
   overriding procedure On_Release (Self : in out Flat; Batch : Market.Replay.Batch;
                                    Decisions : in out G.Decision_Set) is null;
   overriding procedure Finish (Self : in out Flat; Outcome : G.Run_Outcome) is null;
   Calls : Natural := 0;
   function Fixed (Item : A.Parameters; Finance : P.Configuration) return G.Strategy'Class is
      pragma Unreferenced (Item, Finance);
   begin
      Calls := Calls + 1;
      return Result : Flat;
   end Fixed;
   function Account (Item : A.Parameters; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      Calls := Calls + 1;
      return Result : A.Instance do
         A.Configure (Result, Item, Finance);
      end return;
   end Account;
   L : constant Positive := (if Ada.Command_Line.Argument_Count = 0 then 24
                             else Positive'Value (Ada.Command_Line.Argument (1)));
   Axes : constant A.Axes := (3, 1, 1, 1, [2, 8, 3], [6], [500], [0], 3_000, 7_000);
   Origin : constant W.Provenance := (T.Own ("synthetic"), T.Own ("1"), T.Own ("fast<slow"));
   Input : aliased Market.Replay.Snapshot;
   Openings : Market.Backtest.Execution_Schedule (1 .. L);
   Reads : Natural;
   Policy : constant W.Capture_Policy := (True, 2 * L);
   Budget : constant O.Budget := (3, 6 * L);
   D : constant S.Digest := (others => 'a');
   function Extract (X : W.Experiment) return T.Family is
     (Import.Capture (X, "synthetic", D, D, T.Subset, 0, S.Allow_Stale, (3, L, 2 * L)));
   function Run (Feedback : Boolean; Capture : W.Capture_Policy; Execution : O.Execution_Policy := O.Sequential)
                 return W.Experiment is
   begin
      if Feedback then
         return W.Run_Account (Axes, Origin, Budget, Input'Access, Openings, Optimization_Data.Finance,
                               Account'Access, Execution, Capture => Capture);
      end if;
      return W.Run_Fixed (Axes, Origin, Budget, Input'Access, Openings, Optimization_Data.Finance,
                          Fixed'Access, Execution, Capture => Capture);
   end Run;
   function Owned (Feedback : Boolean) return T.Family is
      Start : constant Time := Clock;
      X : constant W.Experiment := Run (Feedback, Policy);
      Stop : constant Time := Clock;
      ID : constant S.Digest := W.Result_ID (X);
   begin
      pragma Assert (Calls = 2, "factory once");
      pragma Assert (W.Mark_Count (X, 2) = 0 and W.Mark_Count (X, 3) = L);
      pragma Assert (W.Mark_At (X, 3, L).Equity = W.Outcome_At (X, 3).Report.Final.Equity);
      declare
         Ordinary : constant W.Experiment := Run (Feedback, (False, 0));
         Summary : constant T.Family := Extract (Ordinary);
      begin
         pragma Assert (W.Result_ID (Ordinary) = ID and T.Counts (Summary).Aligned = 0);
         pragma Assert (T.Counts (Summary).Missing = 2 and not T.Row (Summary, 1).Summary.Is_Empty);
      end;
      Put_Line ("synthetic sweep account=" & Feedback'Image & " sessions=" & L'Image &
                " capture_seconds=" & To_Duration (Stop - Start)'Image & " id=" & ID);
      return Extract (X);
   end Owned;
begin
   Optimization_Data.Generate (Input, Openings, 2, Reads, Missing => True);
   for Feedback in Boolean loop
      Calls := 0;
      begin
         declare
            X : constant W.Experiment := Run (Feedback, (True, 2 * L - 1));
         begin
            raise Program_Error;
         end;
      exception
         when O.Limit_Exceeded => pragma Assert (Calls = 0);
      end;
      begin
         declare
            X : constant W.Experiment := Run (Feedback, Policy, O.Parallel (2));
         begin
            raise Program_Error;
         end;
      exception
         when O.Invalid_Execution_Policy => pragma Assert (Calls = 0);
      end;
      declare
         F : constant T.Family := Owned (Feedback);
         R : constant C.Report := C.Run (F, 4, C.Average, [], (others => 1_000_000));
      begin
         pragma Assert (Calls = 4 and R.Successful = 6, "no replay");
         pragma Assert (T.Row (F, 2).State = T.Excluded and T.Original (F, 2) = 3);
         pragma Assert (T.Counts (F).Executed = 2 and T.Counts (F).Scheduled = 3, "exclusion accounting");
         pragma Assert (S.Source_Evidence (T.Row (F, 1).Data.Element).Count = L);
      end;
   end loop;
end Test_Capture;
