--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions;
with Market.Backtest.Allocation;

package body Market.Backtest.Portfolios.Test_Checks is
   procedure Run is
      use type Money.Amount;
   begin
      --  Validated replay couples opening presence with a valid close, so the
      --  public engine cannot be fed an unmarked fresh holding. Probe the same
      --  private production checks without injecting a fault into Run.
      pragma Assert (Held_Value (0.0, 0, False, 0.0) = 0);
      for Trial in 1 .. 4 loop
         begin
            case Trial is
               when 1 | 2 =>
                  declare
                     Value : constant Money.Amount :=
                       (if Trial = 1 then Held_Value (1.0, 1, False, 0.0) else Held_Value (0.0, 1, False, 0.0));
                  begin
                     raise Program_Error with "valuation invariant missed:" & Value'Image;
                  end;
               when 3 =>
                  Verify_Identity (100, (Cash => 110, Equity => 110, others => <>));
               when others =>
                  Verify_Identity (100, (Cash => 100, Equity => 110, Realized => 10, others => <>));
            end case;
            raise Program_Error with "accounting invariant missed";
         exception
            when E : Execution_Failure =>
               pragma Assert (Ada.Exceptions.Exception_Message (E) =
                 (case Trial is when 1 => "held_position_has_no_mark", when 2 => "flat_position_has_basis",
                   when others => "portfolio_accounting_identity"));
         end;
      end loop;
   end Run;

   procedure Unmarked_Risk (Account : Account_Snapshot; Batch : Replay.Batch) is
      package A renames Market.Backtest.Allocation;
      use type Money.Amount;
      Settings : constant A.Configuration := (10_000, 10_000, 0, 100.0, (0, 0), 0);
      Copy : Account_Snapshot := Account;
   begin
      --  A normal snapshot always marks a positive holding or accepted buy:
      --  force each condition on an absent slot of a real release to exercise
      --  the allocator's fail-closed behavior without altering the runner.
      Copy.Positions (1).Mark := (Present => False);
      for Trial in 1 .. 2 loop
         if Trial = 2 then
            Copy.Positions (1).Shares := 6.0;
            Copy.Positions (1).Unresolved := (Present => False);
         end if;
         declare
            Plan : constant A.Allocation_Plan := A.Plan
              (Copy, Batch, Settings, [(2, Replay.Key_At (Batch, 2), 5.0, 0)]);
            T : constant A.Totals := A.Summary (A.Before (Plan));
            Row : constant A.Allocation_Row := A.Allocation_At (Plan, 2);
         begin
            pragma Assert (not T.Outstanding.Exposure_Known and then T.Committed_Headroom = 0 and then
                           T.Held_Exposure_Known = (Trial = 1));
            pragma Assert (A.Projected (Plan).Cost_Known = (Trial = 2));
            pragma Assert (not Row.Publish.Present and then Row.Reasons (A.Missing_Valuation));
         end;
      end loop;
   end Unmarked_Risk;
end Market.Backtest.Portfolios.Test_Checks;