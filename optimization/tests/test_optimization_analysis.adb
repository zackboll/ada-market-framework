--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis;

procedure Test_Optimization_Analysis is
   package B renames Market.Backtest;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   use A;
   use type B.Money.Amount, B.Performance.Ratio, O.Coordinates;
   use Ada.Strings.Unbounded;

   Key : constant O.Digest := (others => 'a');
   No_Filters : constant Filters := (others => <>);
   Largest : constant B.Money.Amount := B.Money.Amount'Last;
   Close : constant B.Performance.Ratio := B.Performance.Ratio'Adjacent (0.0, 1.0);

   function Field (Axis : Positive; Index : Natural) return String is (Axis'Image & ":" & Index'Image);
   function Report (Profit : B.Money.Amount; Gain, Risk : B.Performance.Ratio) return B.Portfolios.Report is
     (Final => (Equity => Largest, Commissions => 17, Slippage => 11, others => <>),
      Buys => 2, Sells => 3, Total_Notional => 121, Cash_Deferrals => 7, Unresolved_Targets => 9,
      Metrics => (Net_Profit => Profit, Total_Return => Gain, Maximum_Drawdown => (False, Risk),
                  Annualized_Volatility => (True, 0.0), Sharpe => (Available => False), CAGR => (True, -0.25),
                  Undefined_Returns => 5, Stale_Valuations => 8), others => <>);

   function Small (Ordinal : Positive) return Summary is
      Gains : constant array (1 .. 12) of B.Performance.Ratio :=
        [0.0, Close, -0.5, 0.1, 0.1, 0.1, 0.9, 0.2, -0.25, 0.4, 0.3, 0.0];
      R : B.Portfolios.Report := Report
        ((case Ordinal is when 1 => Largest - 1, when 7 => -Largest, when others => Largest),
         Gains (Ordinal), (if Ordinal = 8 then 0.4 else 0.2));
   begin
      if Ordinal in 8 | 12 then
         return (Executed => False);
      end if;
      if Ordinal /= 2 then
         R.Metrics.Sharpe := (True, 0.0);
      end if;
      if Ordinal = 11 then
         R.Sells := 0;
      end if;
      return (True, R);
   end Small;

   function Small_Input return Summary_Set is
     (Import (O.Create_Grid ([2, 3, 2]), Key, Small'Access, Field'Access));

   --  Build and discard the origin and assessment; all returned values are owned.
   function Owned return Selection is
     (Rank (Evaluate (Small_Input, No_Filters), [(Net_Profit, Maximize), (Total_Return, Maximize)]));

   procedure Metrics_And_Ranking is
      Item : constant Summary_Set := Small_Input;
      R : constant B.Portfolios.Report := Small (2).Report;
      Rules : Filters :=
        (Buy_Fills => (Maximize, (Counter, 2)), Sell_Fills => (Maximize, (Counter, 3)),
         Total_Fills => (Maximize, (Counter, 5)), Total_Return => (Maximize, (Approximate, 0.0)),
         CAGR => (Maximize, (Approximate, -0.25)), Sharpe => (Maximize, (Approximate, 0.0)),
         Maximum_Drawdown => (Minimize, (Approximate, 0.2)), Annualized_Volatility => (Minimize, (Approximate, 0.0)),
         Commissions => (Minimize, (Monetary, 17)), Stale_Valuations => (Minimize, (Counter, 8)),
         Undefined_Returns => (Minimize, (Counter, 5)), Cash_Deferrals => (Minimize, (Counter, 7)),
         Unresolved_Targets => (Minimize, (Counter, 9)), others => <>);
      Status : Decision;
      Lex : constant Selection := Owned;
      Expected : constant array (1 .. 10) of Positive := [10, 11, 4, 5, 6, 2, 9, 3, 1, 7];
   begin
      pragma Assert (Read (R, Final_Equity) = (Monetary, Largest) and Read (R, Net_Profit) = (Monetary, Largest)
         and Read (R, Commissions) = (Monetary, 17) and Read (R, Slippage) = (Monetary, 11)
         and Read (R, Executed_Notional) = (Monetary, 121) and Read (R, Buy_Fills) = (Counter, 2)
         and Read (R, Sell_Fills) = (Counter, 3) and Read (R, Total_Fills) = (Counter, 5)
         and Read (R, Cash_Deferrals) = (Counter, 7) and Read (R, Unresolved_Targets) = (Counter, 9)
         and Read (R, Stale_Valuations) = (Counter, 8) and Read (R, Undefined_Returns) = (Counter, 5)
         and Read (R, Total_Return) = (Approximate, Close) and Read (R, CAGR) = (Approximate, -0.25)
         and Read (R, Maximum_Drawdown) = (Approximate, 0.2)
         and Read (R, Annualized_Volatility) = (Approximate, 0.0) and Read (R, Sharpe).Kind = Absent);
      pragma Assert (Read ((R with delta Buys => Natural'Last, Sells => Natural'Last), Total_Fills) =
         (Counter, Exact_Count'Last));
      declare
         Missing : constant B.Portfolios.Report :=
           (R with delta Metrics => (R.Metrics with delta CAGR => (Available => False),
                                     Annualized_Volatility => (Available => False)));
      begin
         pragma Assert (Read (Missing, CAGR).Kind = Absent and Read (Missing, Annualized_Volatility).Kind = Absent);
      end;
      declare
         Filtered : constant Assessment := Evaluate (Item, Rules);
         Ordered : constant Selection := Rank (Filtered, [(Sharpe, Maximize)]);
      begin
         pragma Assert (Eligible (Status_At (Filtered, 1)) and Count (Ordered) = 6);
         Status := Status_At (Ordered, 2);
         pragma Assert (Status.Missing_Filter (Sharpe) and Status.Missing_Objective (Sharpe) and not Eligible (Status));
         Status := Status_At (Filtered, 11);
         pragma Assert (Status.Rejected (Sell_Fills) and Status.Rejected (Total_Fills) and not Eligible (Status));
         pragma Assert (Status_At (Filtered, 8) = (Executed => False, others => <>));
         pragma Assert (Status_At (Filtered, 3).Rejected (Total_Return));
         declare
            More : constant Filters := (Rules with delta Net_Profit => (Maximize, (Monetary, 0)));
            Front : constant Selection := Pareto (Evaluate (Item, More), [(Total_Return, Maximize)]);
         begin
            --  The filter excludes the highest return before dominance.
            pragma Assert (Count (Front) = 1 and Ordinal_At (Front, 1) = 10 and
                           Status_At (Front, 7).Rejected (Net_Profit));
         end;
      end;
      pragma Assert (Count (Lex) = Expected'Length and Origin (Lex) = Key and Method (Lex) = Lexicographic);
      pragma Assert (for all I in Expected'Range => Ordinal_At (Lex, I) = Expected (I));
      pragma Assert (Objectives_Equal (Lex, 4, 5) and not Objectives_Equal (Lex, 1, 2));
      declare
         Again : constant Selection := Owned;
         Asc : constant Selection := Rank (Evaluate (Item, No_Filters), [(Total_Return, Minimize)]);
      begin
         pragma Assert (Ordinal_At (Asc, 1) = 3 and Ordinal_At (Asc, 3) = 1 and Ordinal_At (Asc, 4) = 2);
         pragma Assert (for all I in Expected'Range => Ordinal_At (Again, I) = Ordinal_At (Lex, I));
      end;
      Rules (Buy_Fills) := (Maximize, (Counter, 99));
      pragma Assert (Count (Rank (Evaluate (Item, Rules), [(Total_Return, Maximize)])) = 0);
      begin
         Rules (Buy_Fills) := (Maximize, (Monetary, 1));
         Status := Status_At (Evaluate (Item, Rules), 1);
         raise Program_Error with "accepted wrong-kind filter";
      exception
         when Invalid_Configuration => null;
      end;
      for Kind in 1 .. 2 loop
         declare
            Bad : constant Objectives :=
              (if Kind = 1 then [] else [(CAGR, Minimize), (CAGR, Maximize)]);
         begin
            raise Program_Error with Count (Rank (Evaluate (Item, No_Filters), Bad))'Image;
         exception
            when Invalid_Configuration => null;
         end;
      end loop;
   end Metrics_And_Ranking;

   procedure Geometry is
      Item : constant Assessment := Evaluate (Small_Input, (Sell_Fills => (Maximize, (Counter, 3)), others => <>));
      G : constant O.Grid := Grid_Of (Item);
      S : constant Rectangle := Slice (Item, 3, 1, [2 => 2], Total_Return);
      L : constant Axis_Slice := Along (Item, 2, 2, Sharpe);
      K : constant Local_Statistics := Neighborhood (Item, 5, (Total_Return, Maximize), (Approximate, 0.1));
   begin
      --  Independent nested-loop indexing oracle for all raw positions.
      for I in 1 .. 2 loop
         for J in 1 .. 3 loop
            for H in 1 .. 2 loop
               declare
                  Flat : constant Positive := 6 * (I - 1) + 2 * (J - 1) + H;
               begin
                  pragma Assert (O.At_Ordinal (G, Flat) = [I, J, H]);
                  pragma Assert (O.To_Ordinal (G, [5 => I, 6 => J, 7 => H]) = Flat);
               end;
            end loop;
         end loop;
      end loop;
      pragma Assert (S.First_Axis = 3 and S.Second_Axis = 1 and To_String (S.First_Name) = " 3: 0"
         and To_String (S.Second_Values (2)) = " 1: 2" and S.Fixed = [2]);
      pragma Assert (S.Data (1, 1).Ordinal = 3 and S.Data (1, 2).Ordinal = 9
         and S.Data (2, 1).Ordinal = 4 and S.Data (2, 2).Ordinal = 10);
      pragma Assert (L.Data (1).Ordinal = 2 and L.Data (1).Value.Kind = Absent
         and L.Data (2).Ordinal = 4 and L.Data (3).Ordinal = 6);
      pragma Assert (Neighbors (Item, 2, 3, Total_Return).After.Ordinal = 0);
      pragma Assert (Neighbors (Item, 6, 2, Total_Return).After.Ordinal = 0);
      pragma Assert (Neighbors (Item, 10, 2, Sharpe).Before.Ordinal = 8 and
         not Neighbors (Item, 10, 2, Sharpe).Before.Executed and Along (Item, 10, 2, Sharpe).Data (1).Ordinal = 8);
      pragma Assert (Neighbors (Item, 2, 1, Total_Return).After.Ordinal = 8
                     and not Neighbors (Item, 2, 1, Total_Return).After.Executed);
      pragma Assert (Neighbors (Item, 5, 1, Total_Return).After.Executed
                     and not Neighbors (Item, 5, 1, Total_Return).After.Filter_Eligible);
      pragma Assert (K.Potential = 3 and K.Executed = 3 and K.Eligible = 2 and K.Available = 3 and K.Usable = 2);
      pragma Assert (K.Minimum = (Approximate, -0.5) and K.Maximum = (Approximate, 0.1)
         and abs (K.Mean.Value + 0.2) < 1.0E-15 and abs (K.Maximum_Adverse.Ratio - 0.6) < 1.0E-15
         and K.Fraction_Meeting.Value = 0.5);
      declare
         Money : constant Local_Statistics := Neighborhood
           (Item, 1, (Net_Profit, Maximize), (Monetary, Largest));
         Missing : constant Local_Statistics := Neighborhood
           (Item, 4, (Sharpe, Maximize), (Approximate, 0.0));
         Missing_Center : constant Local_Statistics := Neighborhood
           (Item, 2, (Sharpe, Minimize), (Approximate, 0.0));
         Count_Change : constant Local_Statistics := Neighborhood
           (Item, 9, (Cash_Deferrals, Minimize), (Counter, 7));
         Empty : constant Local_Statistics := Neighborhood
           (Evaluate (Small_Input, (Buy_Fills => (Maximize, (Counter, 55)), others => <>)),
            2, (Sharpe, Maximize), (Approximate, 0.0));
      begin
         pragma Assert (Money.Maximum_Adverse.Amount = Money_Difference'Last - 1);
         pragma Assert (Missing.Potential = 4 and Missing.Available = 3 and Missing.Usable = 3);
         pragma Assert (Missing_Center.Usable = 2 and Missing_Center.Center_Cell.Value.Kind = Absent and
            Missing_Center.Maximum_Adverse.Kind = Absent and Missing_Center.Fraction_Meeting.Value = 1.0);
         pragma Assert (Count_Change.Maximum_Adverse = (Counter, 0) and Count_Change.Mean.Value = 7.0);
         pragma Assert (Empty.Potential = 3 and Empty.Executed = 2 and Empty.Available = 2
            and Empty.Eligible = 0 and Empty.Usable = 0 and not Empty.Mean.Available
            and Empty.Maximum_Adverse.Kind = Absent and not Empty.Fraction_Meeting.Available);
      end;
      begin
         raise Program_Error with O.To_Ordinal (G, [1, 4, 1])'Image;
      exception
         when Constraint_Error => null;
      end;
      begin
         raise Program_Error with Slice (Item, 3, 1, [4], Total_Return).Fixed_Length'Image;
      exception
         when Constraint_Error => null;
      end;
      begin
         raise Program_Error with Slice (Item, 3, 3, [2], Total_Return).Fixed_Length'Image;
      exception
         when Invalid_Configuration => null;
      end;
   end Geometry;

   procedure Distributions is
      type Pattern is (Tradeoff, Dominant_Last, Identical, Mixed);
      N : constant Positive := O.Max_Candidates;
      Current : Pattern;

      function X (I : Positive) return Integer is
        (case Current is when Tradeoff | Dominant_Last => I, when Identical => 0, when Mixed => I mod 13 - 6);
      function Y (I : Positive) return Integer is
        (case Current is when Tradeoff => -I, when Dominant_Last => I, when Identical => 0, when Mixed => I mod 11);
      function Row (Ordinal : Positive) return Summary is
         R : B.Portfolios.Report := Report (0, B.Performance.Ratio (X (Ordinal)), 0.0);
      begin
         if Current /= Mixed or else Ordinal mod 5 /= 0 then
            R.Metrics.Sharpe := (True, -B.Performance.Ratio (Y (Ordinal)));
         end if;
         return (True, R);
      end Row;

      --  Independent oracle evaluates the two original integer coordinates,
      --  scans every possible dominator, and computes rank positions by counts.
      function Available (I : Positive) return Boolean is (Current /= Mixed or else I mod 5 /= 0);
      By : constant Objectives := [(Total_Return, Maximize), (Sharpe, Minimize)];
   begin
      for Mode in Pattern loop
         Current := Mode;
         declare
            Size : constant Positive := (if Mode = Mixed then 90 else N);
            Item : constant Assessment := Evaluate (Import (O.Create_Grid ([Size]), Key, Row'Access, Field'Access),
                                                    No_Filters);
            Sorted : constant Selection := Rank (Item, By);
            Front : constant Selection := Pareto (Item, By);
            Next : Positive := 1;
         begin
            for I in 1 .. Size loop
               if Available (I) then
                  declare
                     Rank_Index : Positive := 1;
                     Dominated : Boolean := False;
                  begin
                     for J in 1 .. Size loop
                        if Available (J) then
                           if X (J) > X (I) or else (X (J) = X (I) and then
                             (Y (J) > Y (I) or else (Y (J) = Y (I) and then J < I)))
                           then
                              Rank_Index := Rank_Index + 1;
                           end if;
                           if X (J) >= X (I) and then Y (J) >= Y (I) and then (X (J) > X (I) or else Y (J) > Y (I)) then
                              Dominated := True;
                           end if;
                        end if;
                     end loop;
                     pragma Assert (Ordinal_At (Sorted, Rank_Index) = I);
                     if not Dominated then
                        pragma Assert (Ordinal_At (Front, Next) = I);
                        Next := Next + 1;
                     end if;
                  end;
               else
                  pragma Assert (Status_At (Front, I).Missing_Objective (Sharpe));
               end if;
            end loop;
            pragma Assert (Count (Front) = Next - 1);
            pragma Assert (Method (Front) = First_Frontier and Rules_Of (Front) = No_Filters);
         end;
      end loop;
   end Distributions;

   function Excluded (Ordinal : Positive) return Summary is
      pragma Unreferenced (Ordinal);
   begin
      return (Executed => False);
   end Excluded;

   procedure Empty_Cases is
      Item : constant Assessment := Evaluate (Import (O.Create_Grid ([1, 0, 3]), Key, Excluded'Access, Field'Access),
                                              No_Filters);
      Empty : constant Rectangle := Slice (Item, 1, 2, [3], Sharpe);
      None : constant Assessment := Evaluate (Import (O.Create_Grid ([1, 3]), Key, Excluded'Access, Field'Access),
                                              No_Filters);
      Exclusions : constant Rectangle := Slice (None, 1, 2, [], Sharpe);
   begin
      pragma Assert (Empty.First_Length = 1 and Empty.Second_Length = 0 and Count (Rank (Item, [(Sharpe, Maximize)])) = 0);
      pragma Assert (Exclusions.Data (1, 3).Ordinal = 3 and not Exclusions.Data (1, 3).Executed);
      pragma Assert (Count (Pareto (None, [(Sharpe, Minimize)])) = 0);
      pragma Assert (O.To_Ordinal (O.Create_Grid ([]), []) = 1);
      declare
         Sixteen : constant O.Grid := O.Create_Grid ([1 .. 12 => 2, 13 .. 16 => 1]);
      begin
         pragma Assert (O.At_Ordinal (Sixteen, 4_096) = [1 .. 12 => 2, 13 .. 16 => 1]);
         pragma Assert (O.To_Ordinal (Sixteen, [1 .. 12 => 2, 13 .. 16 => 1]) = 4_096);
      end;
   end Empty_Cases;

   procedure Holes is
      function Row (Ordinal : Positive) return Summary is
        (if Ordinal = 2 then (Executed => False) else (True, Report (0, 0.0, 0.0)));
      Item : constant Assessment := Evaluate (Import (O.Create_Grid ([3]), Key, Row'Access, Field'Access), No_Filters);
      Pair : constant Neighbor_Pair := Neighbors (Item, 1, 1, Total_Return);
      Full : constant Axis_Slice := Along (Item, 1, 1, Total_Return);
   begin
      pragma Assert (Pair.Before.Ordinal = 0 and Pair.After.Ordinal = 2 and not Pair.After.Executed);
      pragma Assert (Full.Data (3).Ordinal = 3 and Full.Data (3).Executed);
   end Holes;

   procedure Nonfinite is
      Zero : B.Performance.Ratio := 0.0 with Volatile;
      Bad : B.Performance.Ratio;
      procedure Check (Ratio : B.Performance.Ratio) is
         R : constant B.Portfolios.Report := Report (0, Ratio, 0.0);
      begin
         begin
            raise Program_Error with Read (R, Total_Return).Kind'Image;
         exception
            when Invalid_Metric => null;
         end;
         begin
            raise Program_Error with Status_At
              (Evaluate (Small_Input, [Total_Return => (Maximize, (Approximate, Ratio)), others => <>]),
               1).Executed'Image;
         exception
            when Invalid_Metric => null;
         end;
      end Check;
   begin
      Bad := 1.0 / Zero;
      Check (Bad);
      Bad := Zero / Zero;
      Check (Bad);
   end Nonfinite;

   procedure Extreme_Neighborhood is
      M : constant B.Performance.Ratio := B.Performance.Ratio'Last;
      function Row (Ordinal : Positive) return Summary is
        (True, Report (0, (if Ordinal = 2 then -M else M), 0.0));
      Item : constant Assessment := Evaluate (Import (O.Create_Grid ([3]), Key, Row'Access, Field'Access), No_Filters);
      S : constant Local_Statistics := Neighborhood (Item, 2, (Total_Return, Maximize), (Approximate, M));
   begin
      pragma Assert (S.Usable = 2 and S.Mean.Value = M and S.Fraction_Meeting.Value = 1.0);
      begin
         raise Program_Error with Neighborhood (Item, 2, (Total_Return, Minimize), (Approximate, M)).Usable'Image;
      exception
         when Invalid_Metric => null;
      end;
   end Extreme_Neighborhood;
begin
   Metrics_And_Ranking;
   Geometry;
   Distributions;
   Empty_Cases;
   Holes;
   Nonfinite;
   Extreme_Neighborhood;
   Ada.Text_IO.Put_Line ("optimization analysis: independent qualification passed");
end Test_Optimization_Analysis;
