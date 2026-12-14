--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Generic_Array_Sort;
with Ada.Numerics.Big_Numbers.Big_Integers;
with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Real_Time;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with System;

package body Market.Validation.Statistics.Bootstrap is
   subtype Ratio is Performance.Ratio;
   subtype Metric is Performance.Metric;
   use type Ratio;
   use type Backtest.Money.Amount;
   use type Ada.Real_Time.Time;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Ratio);
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   package Exact is new Big.Signed_Conversions (Backtest.Money.Amount);
   use type Big.Big_Integer;
   package Hashes renames GNAT.SHA256;
   Absent : constant Metric := (Available => False);
   Log_Low : constant Ratio := Math.Log (Ratio'Model_Small);
   Log_High : constant Ratio := Math.Log (Ratio'Last);

   procedure Generate
     (State : in out Random.Generator; Method : Sampling_Method; Source_Count, Block_Length : Positive;
      Into : out Indices)
   is
      Remaining : Natural := 0;
      Index : Positive := 1;
   begin
      if Into'Length = 0 or else Block_Length > Source_Count or else
        (Method = Independent and then Block_Length /= 1)
      then
         raise Invalid_Configuration with "path_or_block_length";
      end if;
      for I in Into'Range loop
         if Remaining = 0 then
            Index := Natural (Random.Below (State, Random.Word (Source_Count))) + 1;
            Remaining := Block_Length;
         end if;
         Into (I) := Index;
         Remaining := Remaining - 1;
         Index := (if Index = Source_Count then 1 else Index + 1);
      end loop;
   end Generate;

   --  Prepare exact rational coordinates once per source row. Close rounded
   --  values (including exact ties) are differenced before conversion, as in
   --  VALIDATION-004; well separated values use the cheap floating path.
   type Rational is record
      N, D : Big.Big_Integer;
      Value : Ratio;
   end record;
   Zero : constant Big.Valid_Big_Integer := Big.To_Big_Integer (0);
   One : constant Big.Valid_Big_Integer := Big.To_Big_Integer (1);
   Rational_Zero : constant Rational := (Zero, One, 0.0);

   function Approx (N, D : Big.Valid_Big_Integer) return Ratio is
     (Ratio'Value (Big.To_String (N)) / Ratio'Value (Big.To_String (D)));

   function Reduced (N, D : Big.Valid_Big_Integer) return Rational is
      G : constant Big.Valid_Big_Integer := (if N = Zero then D else Big.Greatest_Common_Divisor (abs N, D));
   begin
      return (N / G, D / G, Approx (N, D));
   end Reduced;

   function Offset (L, R : Rational) return Ratio is
      D : constant Ratio := L.Value - R.Value;
   begin
      if abs D > 1.0E-4 * Ratio'Max (abs L.Value, abs R.Value) then
         return D;
      elsif L.N = R.N and then L.D = R.D then
         return 0.0;
      end if;
      return Approx (L.N * R.D - R.N * L.D, L.D * R.D);
   end Offset;

   function Log_One_Plus (R, Factor : Ratio) return Ratio is
      U : constant Ratio := 1.0 + R;
   begin
      if abs R > 0.5 then
         return Math.Log (Factor);
      elsif U = 1.0 then
         return R;
      end if;
      --  Correct the rounding error in 1 + R. For large losses Factor is
      --  computed from positive exact amounts, never from rounded 1 + R.
      return Math.Log (U) * (R / (U - 1.0));
   end Log_One_Plus;

   function Exp_Minus_One (X : Ratio) return Ratio is
   begin
      if X < Log_Low then
         return -1.0;
      elsif abs X < 1.0E-3 then
         --  Seven Taylor terms; truncation here is below Ratio precision on
         --  the supported GNAT targets, including near-zero drawdowns.
         return X * (1.0 + X * (0.5 + X * (1.0 / 6.0 + X * (1.0 / 24.0 +
                      X * (1.0 / 120.0 + X * (1.0 / 720.0 + X / 5_040.0))))));
      end if;
      return Math.Exp (X) - 1.0;
   end Exp_Minus_One;

   type Prepared is record
      S, B, Active : Rational;
      Log_S, Log_B, Log_Relative : Ratio;
      Zero_S, Zero_B : Boolean;
   end record;
   type Prepared_Rows is array (Positive range <>) of Prepared;

   function Prepare (Row : Observation) return Prepared is
      function Return_Of (P : Period_Return) return Rational is
        (Reduced (Exact.To_Big_Integer (P.After - P.Before), Exact.To_Big_Integer (P.Before)));
      S : constant Rational := Return_Of (Row.Strategy);
      Zero_S : constant Boolean := Row.Strategy.After = 0;
      S_Factor : constant Ratio := Ratio (Row.Strategy.After) / Ratio (Row.Strategy.Before);
      Log_S : constant Ratio := (if Zero_S then 0.0 else Log_One_Plus (S.Value, S_Factor));
   begin
      if Row.Paired then
         declare
            B : constant Rational := Return_Of (Row.Benchmark);
            A : constant Rational := Reduced (S.N * B.D - B.N * S.D, S.D * B.D);
            Zero_B : constant Boolean := Row.Benchmark.After = 0;
            B_Factor : constant Ratio := Ratio (Row.Benchmark.After) / Ratio (Row.Benchmark.Before);
            Log_B : constant Ratio := (if Zero_B then 0.0 else Log_One_Plus (B.Value, B_Factor));
         begin
            return (S, B, A, Log_S, Log_B,
                    (if Zero_S or else Zero_B then 0.0
                     else Log_One_Plus (A.Value / B_Factor, S_Factor / B_Factor)), Zero_S, Zero_B);
         end;
      end if;
      return (S, Rational_Zero, Rational_Zero, Log_S, 0.0, 0.0, Zero_S, False);
   end Prepare;

   type Wealth_Path is record
      Log_Value, Correction, Log_Peak, Maximum, Current : Ratio := 0.0;
      Ruined : Boolean := False;
   end record;

   procedure Advance (W : in out Wealth_Path; Increment : Ratio; Zero_Factor : Boolean) is
   begin
      if Zero_Factor or else W.Ruined then
         W.Ruined := True;
         W.Current := 1.0;
         W.Maximum := 1.0;
      else
         declare
            Adjusted : constant Ratio := Increment - W.Correction;
            Next : constant Ratio := W.Log_Value + Adjusted;
         begin
            --  Compensated accumulation preserves small period changes on
            --  growing paths. Neither a huge peak nor tiny positive wealth
            --  must be exponentiated to calculate drawdown.
            W.Correction := (Next - W.Log_Value) - Adjusted;
            W.Log_Value := Next;
            W.Log_Peak := Ratio'Max (W.Log_Peak, Next);
            W.Current := -Exp_Minus_One (Next - W.Log_Peak);
            W.Maximum := Ratio'Max (W.Maximum, W.Current);
         end;
      end if;
   end Advance;

   function Wealth (W : Wealth_Path) return Metric is
     (if W.Ruined then (True, 0.0)
      elsif W.Log_Value not in Log_Low .. Log_High or else W.Log_Value = Log_High then Absent
      else (True, Math.Exp (W.Log_Value)));

   function Compound (W : Wealth_Path) return Metric is
     (if W.Ruined then (True, -1.0)
      elsif W.Log_Value >= Log_High then Absent
      else (True, Exp_Minus_One (W.Log_Value)));

   function Excess (S, B, R : Wealth_Path) return Metric is
   begin
      if S.Ruined and then B.Ruined then
         return (True, 0.0);
      elsif S.Ruined or else B.Ruined then
         declare
            W : constant Metric := Wealth (if S.Ruined then B else S);
         begin
            return (if not W.Available then Absent elsif S.Ruined then (True, -W.Value) else W);
         end;
      elsif R.Log_Value = 0.0 then
         return (True, 0.0);
      else
         declare
            Positive_Change : constant Boolean := R.Log_Value > 0.0;
            High : constant Ratio := (if Positive_Change then S.Log_Value else B.Log_Value);
            --  Difference of terminal wealths; this form avoids subtracting
            --  nearly equal totals or exponentiating unrepresentable peaks.
            Log_D : constant Ratio := High + Math.Log (-Exp_Minus_One (-abs R.Log_Value));
         begin
            if Log_D < Log_Low or else Log_D >= Log_High then
               return Absent;
            end if;
            return (True, (if Positive_Change then Math.Exp (Log_D) else -Math.Exp (Log_D)));
         end;
      end if;
   end Excess;

   function Analyze (Data : Prepared_Rows; Path : Indices; Paired : Boolean; Annualizer : Ratio;
                     Periods : Performance.Periods_Per_Year) return Metrics
   is
      Answer : Metrics := (others => Absent);
      S, B, Relative : Wealth_Path;
      First : Prepared renames Data (Path (Path'First));
      K : Natural := 0;
      Mean_S, Mean_B, Mean_A, SS, BB, AA, SB, Largest : Ratio := 0.0;
   begin
      for I of Path loop
         declare
            X : Prepared renames Data (I);
            DS : constant Ratio := (if I = Path (Path'First) then 0.0 else Offset (X.S, First.S)) - Mean_S;
            DB, DA, N, Weight : Ratio;
         begin
            Advance (S, X.Log_S, X.Zero_S);
            Largest := Ratio'Max (Largest, -X.S.Value);
            K := K + 1;
            N := Ratio (K);
            Weight := Ratio (K - 1) / N;
            Mean_S := Mean_S + DS / N;
            SS := SS + Weight * DS * DS;
            if Paired then
               Advance (B, X.Log_B, X.Zero_B);
               if not B.Ruined then
                  Advance (Relative, X.Log_Relative, S.Ruined);
               end if;
               DB := (if I = Path (Path'First) then 0.0 else Offset (X.B, First.B)) - Mean_B;
               DA := (if I = Path (Path'First) then 0.0 else Offset (X.Active, First.Active)) - Mean_A;
               Mean_B := Mean_B + DB / N;
               Mean_A := Mean_A + DA / N;
               BB := BB + Weight * DB * DB;
               AA := AA + Weight * DA * DA;
               SB := SB + Weight * DS * DB;
            end if;
         end;
      end loop;
      Answer (Terminal_Wealth) := Wealth (S);
      Answer (Total_Return) := Compound (S);
      Answer (Mean_Return) := (True, First.S.Value + Mean_S);
      Answer (Maximum_Drawdown) := (True, S.Maximum);
      Answer (Current_Drawdown) := (True, S.Current);
      Answer (Ruin) := (True, (if S.Ruined then 1.0 else 0.0));
      Answer (Largest_Period_Loss) := (True, Largest);
      if Paired then
         Answer (Benchmark_Return) := Compound (B);
         Answer (Excess_Return) := Excess (S, B, Relative);
         Answer (Mean_Active) := (True, First.Active.Value + Mean_A);
         if not B.Ruined then
            Answer (Relative_Wealth) := Wealth (Relative);
            Answer (Relative_Return) := Compound (Relative);
            Answer (Relative_Drawdown) := (True, Relative.Maximum);
         end if;
      end if;
      if K >= 2 then
         declare
            Divisor : constant Ratio := Ratio (K - 1);
            Variance : constant Ratio := SS / Divisor;
            Sigma : constant Ratio := Math.Sqrt (Variance);
            Active_Sigma : constant Ratio := Math.Sqrt (AA / Divisor);
         begin
            Answer (Sample_Variance) := (True, Variance);
            Answer (Annualized_Volatility) := (True, Sigma * Annualizer);
            if Sigma > 0.0 then
               Answer (Sharpe) := (True, Answer (Mean_Return).Value * Annualizer / Sigma);
            end if;
            if Paired then
               Answer (Tracking_Error) := (True, Active_Sigma * Annualizer);
               if Active_Sigma > 0.0 then
                  Answer (Information_Ratio) := (True, Answer (Mean_Active).Value * Annualizer / Active_Sigma);
               end if;
               if BB > 0.0 then
                  Answer (Beta) := (True, SB / BB);
                  Answer (Alpha) := (True, Ratio (Periods) *
                    (Answer (Mean_Return).Value - Answer (Beta).Value * (First.B.Value + Mean_B)));
               end if;
            end if;
         end;
      end if;
      return Answer;
   end Analyze;

   procedure Check (E : Evidence; C : Configuration; L : Budget) is
      M : constant Long_Long_Integer := Statistic'Pos (Statistic'Last) + 1;
      N : constant Long_Long_Integer := Long_Long_Integer (C.Replicates);
      Requested : constant Long_Long_Integer := Long_Long_Integer (C.Confidence_Count) +
        Long_Long_Integer (C.Percentile_Count);
      Query_Work : constant Long_Long_Integer := Long_Long_Integer (C.Percentile_Count) +
        3 * Long_Long_Integer (C.Confidence_Count);
      procedure Check_Levels (Items : Levels; Interior : Boolean) is
      begin
         for I in Items'Range loop
            if (Interior and then Items (I) in 0 | Basis_Points'Last) or else
              (I > Items'First and then Items (I) <= Items (I - 1))
            then
               raise Invalid_Configuration with "levels_not_strictly_increasing_or_out_of_range";
            end if;
         end loop;
      end Check_Levels;
   begin
      if C.Replicates = 0 or else C.Horizon = 0 or else C.Block_Length not in 1 .. E.Count or else
        (C.Method = Independent and then C.Block_Length /= 1) or else C.Periods /= E.Periods or else C.Stale /= E.Stale
      then
         raise Invalid_Configuration with "sampling_configuration";
      elsif C.Confidence_Count > 0 and then C.Horizon /= E.Count then
         raise Invalid_Configuration with "confidence_requires_source_horizon";
      elsif E.Undefined /= 0 then
         raise Undefined_Return with "zero_prior_equity";
      elsif E.Count > L.Source_Count or else C.Replicates > L.Replicates or else C.Horizon > L.Horizon or else
        N > L.Samples / Long_Long_Integer (C.Horizon) or else Requested > Long_Long_Integer (L.Levels) or else
        C.Query_Count > L.Queries or else (C.Retain_Replicates and then C.Replicates > L.Retained) or else
        N > L.Distribution_Cells / (M + 1) or else Query_Work > (L.Distribution_Cells - N * (M + 1)) / M
      then
         raise Limit_Exceeded with "bootstrap_budget";
      end if;
      Check_Levels (C.Confidence, True);
      Check_Levels (C.Percentiles, False);
      for Q of C.Events loop
         if (Q.Event = Drawdown_Above and then Q.Threshold > Basis_Points'Last) or else
           (Q.Event not in Drawdown_Above | Wealth_Below and then Q.Threshold /= 0)
         then
            raise Invalid_Configuration with "event_threshold";
         end if;
      end loop;
   end Check;

   function Event_Metric (K : Event_Kind) return Statistic is
     (case K is when Negative_Return => Total_Return, when Ruined => Ruin,
       when Drawdown_Above => Maximum_Drawdown, when Wealth_Below => Terminal_Wealth,
       when Negative_Excess => Excess_Return, when Relative_Below_One => Relative_Wealth,
       when Negative_Active => Mean_Active, when Negative_Alpha => Alpha);

   function Matches (Q : Query; V : Ratio) return Boolean is
     (case Q.Event is when Ruined => V = 1.0, when Relative_Below_One => V < 1.0,
       when Drawdown_Above => V > Ratio (Q.Threshold) / 10_000.0,
       when Wealth_Below => V < Ratio (Q.Threshold) / 10_000.0,
       when others => V < 0.0);

   type Columns is array (Statistic range <>, Positive range <>) of Ratio;
   type Counts is array (Statistic) of Natural;

   --  A checked budget precedes all workspace allocation. Put large work
   --  arrays in one heap workspace, not on the Ada task stack.
   type Workspace (N, H, R : Positive) is limited record
      Data : Prepared_Rows (1 .. N);
      Path : Indices (1 .. H);
      Original : Indices (1 .. N);
      Samples : Columns (Statistic, 1 .. R);
      Sorted : Distributions.Values (1 .. R);
   end record;
   type Work_Access is access Workspace;
   procedure Free is new Ada.Unchecked_Deallocation (Workspace, Work_Access);

   function Run (Item : Source; Settings : Configuration; Limits : Budget; Profile : access Timings := null) return Result is
   begin
      Check (Item.Info, Settings, Limits);
      declare
         function Execute (W : not null Work_Access) return Result;

         function Execute (W : not null Work_Access) return Result is
            use Ada.Real_Time;
            C : Configuration renames Settings;
            E : Evidence renames Item.Info;
            procedure Sort is new Ada.Containers.Generic_Array_Sort
              (Positive, Ratio, Distributions.Values, "<");
            Root : Random.Generator := Random.Initialize (C.Seed);
            H, Index_Hash : Hashes.Context := Hashes.Initial_Context;
            Available : Counts := (others => 0);
            T : Timings := (others => 0.0);
            Start : Time;
            Annualizer : constant Ratio := Math.Sqrt (Ratio (C.Periods));
            Minimum : constant Natural := Natural ((Long_Long_Integer (C.Replicates) *
              Long_Long_Integer (C.Minimum_Coverage) + 9_999) / 10_000);
            --  Fixed-size chunks bound memory independently of horizon.
            Buffer : String (1 .. 4_096);
            Used : Natural := 0;
            procedure Record_Index (I : Positive) is
            begin
               Buffer (Used + 1) := Character'Val (I / 256);
               Buffer (Used + 2) := Character'Val (I mod 256);
               Used := Used + 2;
               if Used = Buffer'Length then
                  Hashes.Update (Index_Hash, Buffer);
                  Used := 0;
               end if;
            end Record_Index;
            procedure Add (Value : String) is
            begin
               Frame (H, Value);
            end Add;
            procedure Begin_Stage is
            begin
               if Profile /= null then
                  Start := Clock;
               end if;
            end Begin_Stage;
            procedure End_Stage (Total : in out Duration) is
            begin
               if Profile /= null then
                  Total := Total + To_Duration (Clock - Start);
               end if;
            end End_Stage;
         begin
            return Output : Result (C.Confidence_Count, C.Percentile_Count, C.Query_Count) do
               Output.Info := E;
               Output.Design := C;
               Output.Losses := (others => (0, 0, 0, Absent));
               if C.Retain_Replicates then
                  Output.Retained.Reserve_Capacity (Ada.Containers.Count_Type (C.Replicates));
               end if;
               Begin_Stage;
               for I in 1 .. E.Count loop
                  W.Data (I) := Prepare (Item.Data (I));
                  W.Original (I) := I;
               end loop;
               Output.Original := Analyze (W.Data, W.Original, E.Paired, Annualizer, C.Periods);
               End_Stage (T.Analysis);
               for R in 1 .. C.Replicates loop
                  declare
                     V : Metrics;
                     Stream : Random.Generator := Random.Initialize (Random.Next_Word (Root));
                  begin
                     Begin_Stage;
                     Generate (Stream, C.Method, E.Count, C.Block_Length, W.Path);
                     for I of W.Path loop
                        Record_Index (I);
                     end loop;
                     End_Stage (T.Sampling);
                     Begin_Stage;
                     V := Analyze (W.Data, W.Path, E.Paired, Annualizer, C.Periods);
                     for K in Statistic loop
                        if V (K).Available then
                           Available (K) := Available (K) + 1;
                           W.Samples (K, Available (K)) := V (K).Value;
                        end if;
                     end loop;
                     for J in C.Events'Range loop
                        declare
                           F : Frequency renames Output.Losses (J);
                           Measure : Metric renames V (Event_Metric (C.Events (J).Event));
                        begin
                           if Measure.Available then
                              F.Valid := F.Valid + 1;
                              if Matches (C.Events (J), Measure.Value) then
                                 F.Occurrences := F.Occurrences + 1;
                              end if;
                           else
                              F.Unavailable := F.Unavailable + 1;
                           end if;
                        end;
                     end loop;
                     if C.Retain_Replicates then
                        Output.Retained.Append (V);
                     end if;
                     End_Stage (T.Analysis);
                  end;
               end loop;
               Begin_Stage;
               Hashes.Update (Index_Hash, Buffer (1 .. Used));
               Output.Index_ID := Hashes.Digest (Index_Hash);
               End_Stage (T.Sampling);
               for F of Output.Losses loop
                  if F.Valid > 0 then
                     F.Fraction := (True, Ratio (F.Occurrences) / Ratio (F.Valid));
                  end if;
               end loop;
               for K in Statistic loop
                  declare
                     Values : Distributions.Values renames W.Sorted (1 .. Available (K));
                     D : Distributions.Summary renames Output.Aggregates (K);
                  begin
                     for I in Values'Range loop
                        Values (I) := W.Samples (K, I);
                     end loop;
                     Begin_Stage;
                     Sort (Values);
                     End_Stage (T.Sorting);
                     D := Distributions.Summarize (Values, C.Replicates, Minimum);
                     for I in C.Percentiles'Range loop
                        Output.Percentile_Data (I, K) :=
                          (if D.Insufficient then Absent else Distributions.Quantile (Values, 2 * C.Percentiles (I)));
                     end loop;
                     for I in C.Confidence'Range loop
                        declare
                           P : constant Basis_Points := C.Confidence (I);
                           Qualified : constant Boolean := not D.Insufficient and then Output.Original (K).Available;
                        begin
                           Output.Interval_Data (I, K) :=
                             (K, P, Output.Original (K),
                              (if Qualified then Distributions.Quantile (Values, 10_000 - P) else Absent),
                              (if Qualified then Distributions.Quantile (Values, 10_000 + P) else Absent),
                              D.Available, C.Method, C.Block_Length, C.Horizon, E.Count);
                        end;
                     end loop;
                  end;
               end loop;
               Add (Version);
               Add (Random.Version);
               Add (E.ID);
               Add (C.Method'Image);
               Add (C.Seed'Image);
               Add (C.Block_Length'Image);
               Add (C.Replicates'Image);
               Add (C.Horizon'Image);
               Add (C.Periods'Image);
               Add (C.Stale'Image);
               Add (C.Minimum_Coverage'Image);
               Add (C.Retain_Replicates'Image);
               Add (C.Confidence_Count'Image);
               for P of C.Confidence loop
                  Add (P'Image);
               end loop;
               Add (C.Percentile_Count'Image);
               for P of C.Percentiles loop
                  Add (P'Image);
               end loop;
               Add (C.Query_Count'Image);
               for Q of C.Events loop
                  Add (Q.Event'Image);
                  Add (Q.Threshold'Image);
               end loop;
               Add (Output.Index_ID);
               Output.ID := Hashes.Digest (H);
               if Profile /= null then
                  Profile.all := T;
               end if;
            end return;
         end Execute;

         --  Normal and exceptional completion release the single workspace.
         W : Work_Access := new Workspace (Item.Info.Count, Settings.Horizon, Settings.Replicates);
      begin
         return Output : Result := Execute (W) do
            Free (W);
         end return;
      exception
         when others =>
            Free (W);
            raise;
      end;
   end Run;

   function Source_Of (Item : Result) return Evidence is (Item.Info);
   function Settings_Of (Item : Result) return Configuration is (Item.Design);
   function Interpretation_Of (Item : Result) return Interpretation is
     (if Item.Design.Horizon = Item.Info.Count then Historical_Horizon else Scenario);
   function Historical (Item : Result) return Metrics is (Item.Original);
   function Distribution (Item : Result; Kind : Statistic) return Distributions.Summary is (Item.Aggregates (Kind));
   function Percentile (Item : Result; Kind : Statistic; Index : Positive) return Metric is (Item.Percentile_Data (Index, Kind));
   function Interval (Item : Result; Kind : Statistic; Index : Positive) return Confidence_Interval is (Item.Interval_Data (Index, Kind));
   function Frequency_At (Item : Result; Index : Positive) return Frequency is (Item.Losses (Index));
   function Replicate (Item : Result; Index : Positive) return Metrics is (Item.Retained (Index));
   function Identity (Item : Result) return Digest is (Item.ID);
   function Index_Identity (Item : Result) return Digest is (Item.Index_ID);
   function Payload_Bytes (Item : Result) return Long_Long_Integer is
     (Item'Size / System.Storage_Unit + Long_Long_Integer (Item.Retained.Length) * (Metrics'Size / System.Storage_Unit));
end Market.Validation.Statistics.Bootstrap;