--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest.Allocation;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Backtest.Portfolios.Test_Checks;
with Market.Strategies;
with Replay_Test_Data;

procedure Test_Allocation is
   package D renames Replay_Test_Data;
   package B renames D.B;
   package C renames D.C;
   package R renames D.R;
   package K renames D.S;
   package BT renames Market.Backtest;
   package A renames BT.Allocation;
   package M renames BT.Money;
   package P renames BT.Portfolios;
   package S renames Market.Strategies;
   use type A.Allocation_Row, A.Disposition, A.Mark_Quality, A.Target_View, M.Amount, S.Quantity;

   type Scenario is (Grid, Pending, High_Price, Zero_Equity, Maximum);
   type Consumer is limited new P.Account_Strategy with record
      Case_Of : Scenario;
      Early : A.Allocation_Row;
      Previous : R.Batch;
   end record;
   overriding procedure Start (Self : in out Consumer) is null;
   overriding procedure Finish (Self : in out Consumer; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Consumer; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);

   overriding procedure On_Account_Release
     (Self : in out Consumer; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
      Seq : constant Positive := P.Information (Account).Sequence;
      Left : constant K.Series := R.Key_At (Batch, 1);
      Right : constant K.Series := R.Key_At (Batch, 2);
      Wide : constant A.Configuration := (10_000, 10_000, 0, S.Target_Quantity'Last, (0, 0), 0);
      function Target (Plan : A.Allocation_Plan; Slot : Positive) return S.Target_Quantity is
         Row : constant A.Allocation_Row := A.Allocation_At (Plan, Slot);
      begin
         return (if Row.Publish.Present then Row.Publish.Shares else 0.0);
      end Target;

      procedure Reject (Requests : A.Request_List; Other : R.Batch := Batch) is
      begin
         declare
            Plan : constant A.Allocation_Plan := A.Plan (Account, Other, Wide, Requests);
            pragma Unreferenced (Plan);
         begin
            raise Program_Error with "invalid allocation request accepted";
         end;
      exception
         when A.Invalid_Request => null;
      end Reject;
   begin
      case Self.Case_Of is
         when Grid =>
            if Seq = 1 then
               Self.Previous := Batch;
               declare
                  Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Wide, [(1, Left, 1.0, 0)]);
               begin
                  pragma Assert (A.Allocation_At (Plan, 1).Reasons (A.Warm_Up) and then
                                 not A.Allocation_At (Plan, 1).Publish.Present);
               end;
               return;
            end if;
            declare
               Empty : R.Batch;
               Bad_Fee : A.Configuration := Wide;
            begin
               Reject ([(0, Left, 0.0, 0)]);
               Reject ([(3, Left, 0.0, 0)]);
               Reject ([(1, Right, 0.0, 0)]);
               Reject ([(1, Left, -0.00000001, 0)]);
               Reject ([(1, Left, 0.0, 0), (1, Left, 0.0, 0)]);
               Reject ([(1, Left, 0.0, 0), (2, Right, 0.0, 0), (1, Left, 0.0, 0)]);
               Reject ([], Empty);
               Reject ([], Self.Previous);
               Bad_Fee.Commission.Fixed := -1;
               begin
                  declare
                     Risk : constant A.Assessment := A.Assess (Account, Bad_Fee);
                     pragma Unreferenced (Risk);
                  begin
                     raise Program_Error with "invalid estimated commission accepted";
                  end;
               exception
                  when BT.Costs.Invalid_Commission => null;
               end;
            end;
            --  At $1 per share, one share tick is one USD tick. Independently
            --  enumerate whole ticks, do not call the monetary or sizing API.
            for Individual_Percent in 0 .. 4 loop
               for Aggregate_Percent in 0 .. 4 loop
                  for Cash_Percent in 0 .. 4 loop
                     for Fee in 0 .. 2 loop
                        declare
                           I_Cap : constant Natural := 7 * Individual_Percent / 4;
                           A_Cap : constant Natural := 7 * Aggregate_Percent / 4;
                           Reserve : constant Natural := (7 * Cash_Percent + 3) / 4;
                           Settings : constant A.Configuration :=
                             (Individual_Percent * 2_500, Aggregate_Percent * 2_500, Cash_Percent * 2_500,
                              0.00000005, (M.Amount (Fee), 0), 0);
                        begin
                           for X in 1 .. 6 loop
                              for Y in 1 .. 6 loop
                                 declare
                                    L, H, L_Cost, H_Cost : Natural := 0;
                                    One : constant A.Request := (1, Left, S.Quantity'Fixed_Value (X), 5);
                                    Two : constant A.Request := (2, Right, S.Quantity'Fixed_Value (Y), 5);
                                    Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Settings, [Two, One]);
                                    Again : constant A.Allocation_Plan := A.Plan (Account, Batch, Settings, [One, Two]);
                                    Totals : constant A.Totals := A.Summary (A.Before (Plan));
                                 begin
                                    for N in 1 .. X loop
                                       if N <= 5 and N <= I_Cap and N <= A_Cap and N + Fee + Reserve <= 7 then
                                          L := N;
                                          L_Cost := N + Fee;
                                       end if;
                                    end loop;
                                    for N in 1 .. Y loop
                                       if N <= 5 and N <= I_Cap and L + N <= A_Cap and L_Cost + N + Fee + Reserve <= 7 then
                                          H := N;
                                          H_Cost := N + Fee;
                                       end if;
                                    end loop;
                                    pragma Assert (Target (Plan, 1) = S.Quantity'Fixed_Value (L));
                                    pragma Assert (Target (Plan, 2) = S.Quantity'Fixed_Value (H));
                                    for Slot in 1 .. 2 loop
                                       pragma Assert (A.Allocation_At (Plan, Slot) = A.Allocation_At (Again, Slot));
                                    end loop;
                                    pragma Assert (Totals.Required_Reserve = M.Amount (Reserve) and then
                                                   Totals.Individual_Cap = M.Amount (I_Cap) and then
                                                   Totals.Aggregate_Cap = M.Amount (A_Cap));
                                    pragma Assert (A.Projected (Plan).Exposure = M.Amount (L + H) and then
                                                   A.Projected (Plan).Purchase_Cost = M.Amount (L_Cost + H_Cost) and then
                                                   not A.Projected (Plan).Aggregate_Breach and then
                                                   not A.Projected (Plan).Cash_Breach);
                                 end;
                              end loop;
                           end loop;
                        end;
                     end loop;
                  end loop;
               end loop;
            end loop;
         when Pending =>
            case Seq is
               when 1 =>
                  declare
                     Costly : constant A.Configuration := (10_000, 10_000, 1_000, 10.0, (M.Parse ("2"), 1_000), 1_000);
                     Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Costly, [(1, Left, 9.0, 0)]);
                  begin
                     --  $11 estimated price; $2 fixed and 10% variable;
                     --  $90 budget gives floor((90 - 2) / 12.1) on the grid.
                     pragma Assert (Target (Plan, 1) = 7.27272727 and then
                                    A.Projected (Plan).Purchase_Cost = M.Parse ("89.99999997"));
                     pragma Assert (A.Allocation_At (Plan, 1).Reasons (A.Cash_Reserve_Limit));
                  end;
                  declare
                     Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Wide,
                       [(1, Left, 8.0, 1), (2, Right, 4.0, 0)]);
                  begin
                     --  $40 to slot 2 by rank; the remaining $60 to slot 1.
                     pragma Assert (Target (Plan, 1) = 6.0 and then Target (Plan, 2) = 4.0);
                     Self.Early := A.Allocation_At (Plan, 1);
                     for Slot in 1 .. 2 loop
                        S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot), Target (Plan, Slot));
                     end loop;
                  end;
               when 2 =>
                  P.Test_Checks.Unmarked_Risk (Account, Batch);
                  declare
                     Settings : constant A.Configuration := (5_000, 9_000, 1_000, 10.0, (0, 0), 0);
                     Kept : constant A.Allocation_Plan := A.Plan (Account, Batch, Settings, [(1, Left, 0.0, 0)]);
                     Risk : constant A.Assessment := A.Before (Kept);
                     T : constant A.Totals := A.Summary (Risk);
                     Replaced : constant A.Allocation_Plan := A.Plan (Account, Batch, Settings, [(2, Right, 0.5, 0)]);
                     Cancelled : constant A.Allocation_Plan := A.Plan (Account, Batch, Settings, [(2, Right, 0.0, 0)]);
                     Breach_Buy : constant A.Allocation_Plan := A.Plan (Account, Batch, Settings, [(2, Right, 5.0, 0)]);
                  begin
                     --  Left has no bar; its $60 pending buy remains live.
                     --  Right bought four at $10 but closed at $30, so
                     --  equity is $180 and the $90 individual cap is breached.
                     pragma Assert (T.Cash = M.Parse ("60") and then T.Equity = M.Parse ("180") and then
                                    T.Outstanding.Purchase_Cost = M.Parse ("60") and then T.Outstanding.Cash_Breach);
                     pragma Assert (A.Risk_At (Risk, 1).Quality = A.Stale and then A.Risk_At (Risk, 2).Individual_Breach);
                     pragma Assert (A.Risk_At (Risk, 2).Weight.Rate = 6_666);
                     pragma Assert (A.Allocation_At (Kept, 1).Reasons (A.Missing_Observation) and then
                                    A.Allocation_At (Kept, 1).Reasons (A.Stale_Valuation) and then
                                    A.Allocation_At (Kept, 1).Final_Target = (True, 6.0));
                     pragma Assert (Target (Replaced, 2) = 0.5 and then A.Allocation_At (Replaced, 2).Reasons (A.Existing_Breach));
                     pragma Assert (A.Projected (Cancelled).Exposure = M.Parse ("180") and then
                                    A.Projected (Cancelled).Aggregate_Breach);
                     pragma Assert (not A.Allocation_At (Breach_Buy, 2).Publish.Present and then
                                    A.Allocation_At (Breach_Buy, 2).Reasons (A.Individual_Limit));
                     S.Set_Target (Decisions, 2, Right, 0.0);
                  end;
               when 3 =>
                  declare
                     --  The actual sale at $30 has settled. The gap left
                     --  six shares pending (Left would cost $600 at open).
                     Limits : constant A.Configuration := (10_000, 10_000, 0, 10.0, (M.Parse ("1"), 0), 0);
                     Kept : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits, [(2, Right, 10.0, 0)]);
                     Replaced : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits,
                       [(1, Left, 3.0, 0), (2, Right, 10.0, 1)]);
                     Cancelled : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits, [(1, Left, 0.0, 0)]);
                  begin
                     pragma Assert (A.Summary (A.Before (Kept)).Cash = M.Parse ("180"));
                     pragma Assert (Target (Kept, 2) = 3.93333333 and then A.Allocation_At (Kept, 2).Reasons (A.Pending_Commitments));
                     pragma Assert (A.Projected (Replaced).Purchase_Cost = M.Parse ("179.99999990") and then
                                    Target (Replaced, 1) = 3.0 and then Target (Replaced, 2) = 4.93333333);
                     pragma Assert (A.Allocation_At (Cancelled, 1).Publish = (True, 0.0) and then
                                    A.Projected (Cancelled).Purchase_Cost = 0);
                     declare
                        Zero : A.Configuration := Limits;
                     begin
                        Zero.Aggregate := 0;
                        declare
                           Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Zero, [(1, Left, 8.0, 0)]);
                        begin
                           pragma Assert (A.Allocation_At (Plan, 1).Publish = (True, 0.0) and then
                                          A.Allocation_At (Plan, 1).Outcome = A.Reduced);
                        end;
                     end;
                  end;
               when 4 =>
                  --  Left filled at $10, leaving $120. Do not fund a new
                  --  purchase with the eligible but unexecuted sale.
                  declare
                     use type B.Price;
                     Limits : constant A.Configuration := (10_000, 10_000, 0, 100.0, (0, 0), 0);
                     Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits,
                       [(1, Left, 0.0, 1), (2, Right, 10.0, 0)]);
                     Normal_Price : constant Boolean := B.Close_Price (R.Observation (Batch, 2)) = 30.0;
                  begin
                     pragma Assert (A.Allocation_At (Plan, 1).Publish = (True, 0.0));
                     pragma Assert (Target (Plan, 2) = (if Normal_Price then 4.0 else 2.0));
                     pragma Assert (A.Projected (Plan).Exposure = M.Parse ("180") and then
                                    A.Projected (Plan).Purchase_Cost = M.Parse ("120"));
                  end;
               when 5 =>
                  declare
                     Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Wide, [(1, Left, 0.0, 0)]);
                     Risk : constant A.Position_Risk := A.Risk_At (A.Before (Plan), 1);
                  begin
                     pragma Assert (Risk.Quality = A.Stale and then Risk.Held = 6.0 and then
                                    Risk.Market_Value = M.Parse ("60") and then A.Projected (Plan).Uses_Stale_Marks);
                     pragma Assert (not A.Allocation_At (Plan, 1).Publish.Present and then
                                    A.Allocation_At (Plan, 1).Reasons (A.Missing_Observation));
                  end;
               when others => null;
            end case;
         when High_Price =>
            if Seq = 1 then
               S.Set_Target (Decisions, 1, Left, 1.0);
            else
               declare
                  Policy : A.Configuration := Wide;
               begin
                  Policy.Slippage := 1;
                  declare
                     Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Policy, [(2, Right, 1.0, 0)]);
                  begin
                     pragma Assert (not A.Projected (Plan).Cost_Known and then A.Projected (Plan).Exposure_Known and then
                                    A.Allocation_At (Plan, 2).Reasons (A.Unusable_Execution_Price) and then
                                    A.Allocation_At (Plan, 2).Reasons (A.Aggregate_Limit) and then
                                    not A.Allocation_At (Plan, 2).Reasons (A.Individual_Limit) and then
                                    A.Allocation_At (Plan, 2).Reasons (A.Pending_Commitments) and then
                                    not A.Allocation_At (Plan, 2).Publish.Present);
                  end;
               end;
            end if;
         when Zero_Equity =>
            declare
               Zero : constant A.Configuration := (0, 0, 0, 10.0, (0, 0), 0);
               Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Zero, [(2, Right, 0.00000001, 0)]);
            begin
               pragma Assert (not A.Allocation_At (Plan, 2).Publish.Present and then
                              A.Allocation_At (Plan, 2).Reasons (A.Individual_Limit));
               if Seq = 1 then
                  S.Set_Target (Decisions, 1, Left, 0.00000001);
               else
                  pragma Assert (A.Summary (A.Before (Plan)).Equity = 0 and then
                                 A.Risk_At (A.Before (Plan), 1).Market_Value = 0 and then
                                 A.Risk_At (A.Before (Plan), 1).Individual_Breach and then
                                 not A.Risk_At (A.Before (Plan), 1).Weight.Defined);
               end if;
            end;
         when Maximum =>
            declare
               Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Wide,
                 [(1, Left, S.Target_Quantity'Last, 0), (2, Right, S.Target_Quantity'Last, 0)]);
            begin
               pragma Assert (A.Summary (A.Before (Plan)).Aggregate_Cap = P.Max_Starting_Capital and then
                              Target (Plan, 1) = S.Target_Quantity'Last and then Target (Plan, 2) = S.Target_Quantity'Last);
               pragma Assert (A.Projected (Plan).Exposure = 2 * (10 ** 28 - 19_999_999_999));
            end;
      end case;
   end On_Account_Release;

   function Run (Kind : Scenario; Perturb : Boolean := False) return A.Allocation_Row is
      use type B.Price;
      Size : constant Positive := (if Kind = Pending then 5 elsif Kind = Maximum then 1 else 2);
      Calendar : constant C.Session_Calendar := D.Schedule (Size);
      Keys : constant R.Series_List := D.Keys (2);
      Schedule : BT.Execution_Schedule (1 .. Size);
      Input : aliased R.Snapshot;
      Strategy : Consumer;
      Capital : constant M.Amount :=
        (case Kind is when Grid => 7, when Zero_Equity => 1, when Maximum => P.Max_Starting_Capital,
         when others => M.Parse ("100"));

      procedure Read
        (Key : K.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
      is
         use type K.Series;
         Remaining : Natural := Limit;
         Left : constant Boolean := Key = Keys (1);
      begin
         for I in Schedule'Range loop
            declare
               Label : constant C.Timestamp := C.Session_At (Calendar, I).Label_UTC;
               Close : constant B.Price :=
                 (case Kind is when Grid => 1.0, when Zero_Equity => 0.00000001, when Maximum => B.Price'Last,
                  when High_Price => (if Left then B.Price'Last else 10.0),
                  when Pending => (if Left or else I = 1 then 10.0 elsif Perturb and then I = 4 then 60.0 else 30.0));
               Open : constant B.Price :=
                 (if Kind = Pending and then Left and then I = 3 then 100.0
                  elsif Kind = Pending and then not Left and then I = 2 then 10.0 else Close);
            begin
               if Label >= First and then Label <= Last and then not (Kind = Pending and then Left and then I in 2 | 5) then
                  Visit (Key, B.Create (B.Symbol (D.Bar (Key, Label, I)), Label, Open, B.Price'Max (Open, Close),
                                        B.Price'Min (Open, Close), Close, 1.0, Key.Provider, Key.Feed, Key.Adjustment));
                  Remaining := Remaining - 1;
                  exit when Remaining = 0;
               end if;
            end;
         end loop;
      end Read;
      Scope : R.Scope := D.Settings (Calendar);
   begin
      for I in Schedule'Range loop
         declare
            Day : constant C.Date := C.Session_At (Calendar, I).Day;
         begin
            Schedule (I) := (Day, Day & "T14:30:00Z");
         end;
      end loop;
      if Kind = Grid then
         Scope.Evaluation_Start := Schedule (2).Day;
      end if;
      Scope.Missing := R.Allow_Missing;
      R.Admit (Input, Scope, Calendar, Keys, Read'Access);
      Strategy.Case_Of := Kind;
      declare
         Result : constant P.Result := P.Run_With_Account
           (Input'Access, Strategy, Schedule, (Capital, S.Target_Quantity'Last,
            ((if Kind = Zero_Equity then 1 else 0), 0), 0, P.Cash_Constrained_Next_Open, 252));
      begin
         pragma Assert (P.Instrument_Count (Result) = 2);
         if Kind = Pending then
            return Strategy.Early;
         end if;
         return (Requested => (Present => False), Outcome => A.Retained, Publish => (Present => False),
                 Final_Target => (Present => False), Estimated_Cost => 0, Reasons => (others => False));
      end;
   end Run;

   Unused : constant array (1 .. 4) of A.Allocation_Row := [Run (Grid), Run (High_Price), Run (Zero_Equity), Run (Maximum)];
   pragma Unreferenced (Unused);
begin
   pragma Assert (Run (Pending) = Run (Pending, Perturb => True));
   Put_Line ("allocation: 13500 exhaustive combinations plus lifecycle, pending and numerical cases passed");
end Test_Allocation;