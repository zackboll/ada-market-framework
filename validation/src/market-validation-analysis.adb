--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Generic_Array_Sort;
with Ada.Containers.Ordered_Maps;
with Market.Backtest.Money;

package body Market.Validation.Analysis is
   package P renames Backtest.Performance;
   use type P.Ratio;
   use type Backtest.Money.Amount;

   type Returns is array (Positive range <>) of P.Ratio;
   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, P.Ratio, Returns);
   package Counts is new Ada.Containers.Ordered_Maps (Optimization.Digest, Positive);

   function Describe (Item : Validation_Run.Result) return Summary is
      Scheduled : constant Natural := Validation_Run.Count (Item);
      Values : Returns (1 .. Scheduled);
      Evaluated, Profitable, Comparable, Changes : Natural := 0;
      Total, Degradation, Drawdown : P.Ratio := 0.0;
      Previous : Optimization.Digest := (others => '0');
      Have_Previous : Boolean := False;
      Have_Current : Boolean := False;
      Selected : Counts.Map;

      procedure Include (Runs : Validation_Run.Evaluation) is
         Test : P.Summary renames Runs.Testing.Report.Metrics;
         Train : P.Summary renames Runs.Selected.Result.Report.Metrics;
         ID : constant Optimization.Digest := Runs.Selected.Parameter_ID;
         Position : Counts.Cursor;
         Inserted : Boolean;
      begin
         Have_Current := True;
         Evaluated := Evaluated + 1;
         Values (Evaluated) := Test.Total_Return;
         Total := Total + Test.Total_Return;
         Degradation := Degradation + (Train.Total_Return - Test.Total_Return);
         Drawdown := P.Ratio'Max (Drawdown, Test.Maximum_Drawdown.Magnitude);
         if Test.Net_Profit > 0 then
            Profitable := Profitable + 1;
         end if;
         if Have_Previous then
            Comparable := Comparable + 1;
            if Previous /= ID then
               Changes := Changes + 1;
            end if;
         end if;
         Previous := ID;
         Selected.Insert (ID, 1, Position, Inserted);
         if not Inserted then
            Selected.Replace_Element (Position, Counts.Element (Position) + 1);
         end if;
      end Include;
   begin
      for Ordinal in 1 .. Scheduled loop
         Have_Current := False;
         Validation_Run.Visit_Evaluation (Item, Ordinal, Include'Access);
         Have_Previous := Have_Current;
      end loop;

      Sort (Values (1 .. Evaluated));
      return Result : Summary (Natural (Selected.Length)) do
         Result.Scheduled := Scheduled;
         Result.Evaluated := Evaluated;
         Result.Unevaluable := Scheduled - Evaluated;
         Result.Profitable := Profitable;
         Result.Profit_Coverage := Evaluated;
         Result.Return_Coverage := Evaluated;
         Result.Degradation_Coverage := Evaluated;
         Result.Drawdown_Coverage := Evaluated;
         Result.Comparable_Pairs := Comparable;
         Result.Parameter_Changes := Changes;
         if Evaluated /= 0 then
            Result.Profitable_Fraction := (True, P.Ratio (Profitable) / P.Ratio (Evaluated));
            Result.Mean_Return := (True, Total / P.Ratio (Evaluated));
            Result.Median_Return := (True, (Values ((Evaluated + 1) / 2) + Values (Evaluated / 2 + 1)) / 2.0);
            Result.Best_Return := (True, Values (Evaluated));
            Result.Worst_Return := (True, Values (1));
            Result.Mean_Degradation := (True, Degradation / P.Ratio (Evaluated));
            Result.Worst_Drawdown := (True, Drawdown);
         end if;
         declare
            Index : Natural := 0;
         begin
            for Position in Selected.Iterate loop
               Index := Index + 1;
               Result.Selections (Index) := (Counts.Key (Position), Counts.Element (Position));
            end loop;
         end;
      end return;
   end Describe;
end Market.Validation.Analysis;
