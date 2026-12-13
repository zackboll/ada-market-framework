--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions;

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
end Market.Backtest.Portfolios.Test_Checks;