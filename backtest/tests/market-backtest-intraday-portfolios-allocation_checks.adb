--  SPDX-License-Identifier: Apache-2.0
with Market.Backtest.Intraday.Allocation;
package body Market.Backtest.Intraday.Portfolios.Allocation_Checks is
   procedure Check (Account : Account_Snapshot; Batch : Replay.Intraday.Batch) is
      package A renames Intraday.Allocation;
      use type Money.Amount, Bars.Price, Strategies.Quantity;
      Copy : Account_Snapshot := Account;
      Limits : constant A.Configuration := (10_000, 10_000, 0, 10.0);
      procedure Reject is
         Item : constant A.Allocation_Plan := A.Plan (Copy, Batch, Limits, []);
      begin
         raise Program_Error with "accepted mismatch" & A.Instrument_Count (Item)'Image;
      end Reject;
   begin
      for Fault in 1 .. 10 loop
         Copy := Account;
         case Fault is
            when 1 => Copy.Info.Sequence := 1;
            when 2 => Copy.Info.Day := "2000-01-02";
            when 3 => Copy.Info.Interval_Index := 2;
            when 4 => Copy.Info.Label := "2000-01-01T14:00:00Z";
            when 5 => Copy.Info.Available_At := Copy.Info.Label;
            when 6 => Copy.Info.Stage := Replay.Warm_Up;
            when 7 => Copy.Marks (2).Origin.Day := "2000-01-02";
            when 8 => Copy.Marks (2).Price := Copy.Marks (2).Price + 1.0;
            when 9 => Copy.Marks (2).Price := 0.0;
            when others => Copy.Holdings (2).Key := Copy.Holdings (1).Key;
         end case;
         begin
            Reject;
         exception
            when A.Invalid_Request => null;
         end;
      end loop;
      --  A retained fractional holding is now above both the tighter
      --  share ceiling and exposure cap. A sale still cannot fund B.
      Copy := Account;
      Copy.Holdings (1).Shares := 1.5;
      Copy.Holdings (1).Basis := Money.Parse ("10");
      Copy.Holdings (1).Market_Value := Money.Notional (Copy.Marks (1).Price, 1.5);
      Copy.Ledger.Market_Value := Copy.Holdings (1).Market_Value;
      Copy.Ledger.Cash := Money.Parse ("2");
      Copy.Ledger.Equity := Copy.Ledger.Cash + Copy.Ledger.Market_Value;
      Copy.Holdings (1).Unresolved := (True, (1, Copy.Info.Label, Copy.Info.Available_At), 0.0);
      Copy.Holdings (1).Desired := Copy.Holdings (1).Unresolved;
      declare
         Plan : constant A.Allocation_Plan := A.Plan
           (Copy, Batch, (5_000, 5_000, 0, 1.0), [(2, Copy.Holdings (2).Key, 1.0, 0)]);
         First : constant A.Allocation_Row := A.Allocation_At (Plan, 1);
         Second : constant A.Allocation_Row := A.Allocation_At (Plan, 2);
      begin
         pragma Assert (First.Original.Pending_Sell = 1.5 and First.Original.Share_Breach
                        and First.Original.Individual_Breach and First.Reasons (A.Existing_Breach));
         pragma Assert (A.Projected (Plan).Exposure = Copy.Ledger.Market_Value
                        and A.Projected (Plan).Uses_Stale_Marks and A.Projected (Plan).Aggregate_Breach);
         pragma Assert (not Second.Publish.Present and Second.Reasons (A.Aggregate_Limit)
                        and Second.Reasons (A.Purchase_Budget) and Second.Reasons (A.Stale_Valuation));
      end;
      for Holding in Boolean loop
         Copy := Account;
         Copy.Marks (1).Price := 0.0;
         if Holding then
            Copy.Holdings (1).Shares := 1.0;
         else
            Copy.Holdings (1).Unresolved := (True, (1, Copy.Info.Label, Copy.Info.Available_At), 1.0);
            Copy.Holdings (1).Desired := Copy.Holdings (1).Unresolved;
         end if;
         declare
            Plan : constant A.Allocation_Plan := A.Plan (Copy, Batch, Limits, [(2, Copy.Holdings (2).Key, 1.0, 0)]);
            T : constant A.Totals := A.Summary (A.Before (Plan));
            R : constant A.Allocation_Row := A.Allocation_At (Plan, 2);
         begin
            pragma Assert (not T.Outstanding.Exposure_Known and T.Committed_Headroom = 0);
            pragma Assert (T.Held_Exposure_Known /= Holding and A.Projected (Plan).Cost_Known = Holding);
            pragma Assert (not R.Publish.Present and R.Reasons (A.Missing_Valuation));
            pragma Assert (not R.Reasons (A.Aggregate_Limit) and not R.Reasons (A.Unusable_Execution_Price));
            declare
               Tight : constant A.Configuration := (0, 10_000, 0, 10.0);
               Test : constant A.Allocation_Plan := A.Plan (Copy, Batch, Tight, [(2, Copy.Holdings (2).Key, 1.0, 0)]);
            begin
               pragma Assert (A.Allocation_At (Test, 2).Reasons (A.Individual_Limit));
            end;
         end;
      end loop;
   end Check;
end Market.Backtest.Intraday.Portfolios.Allocation_Checks;
