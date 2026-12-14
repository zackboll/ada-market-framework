--  SPDX-License-Identifier: Apache-2.0
--  Emit synthetic statistical evidence for statistics_oracle.py and assert
--  admission, limits and ownership contracts. No arguments; nonzero on failure.

with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest;
with Market.Backtest.Money;
with Market.Collection;
with Market.Validation.Statistics.Bootstrap;
with Market.Validation.Statistics.Distributions;
with Market.Validation.Statistics.Random;

procedure Test_Statistics is
   package S renames Market.Validation.Statistics;
   package B renames S.Bootstrap;
   package D renames S.Distributions;
   package R renames S.Random;
   package F renames S.Performance;
   package M renames Market.Backtest.Money;
   use type R.Word, F.Ratio, M.Amount, B.Indices, B.Interpretation, B.Statistic;

   type Amounts is array (Market.Backtest.Schedule_Index range <>) of M.Amount;
   Start : constant Market.Collection.Timestamp := "2024-01-01T14:30:00Z";
   First : constant Time := Ada.Calendar.Formatting.Time_Of (2024, 1, 1);
   Limits : constant B.Budget := (100, 64, 300, 20_000, 20, 8, 64, 2_000);
   Base : constant B.Configuration :=
     (1, 5, 8, B.Independent, 32, 5, 1, 271_828, 252, S.Reject_Stale, 0, True,
      (1 => 9_499), (0, 250, 5_000, 9_500, 10_000),
      ((B.Negative_Return, 0), (B.Ruined, 0), (B.Drawdown_Above, 1_700), (B.Wealth_Below, 8_700),
       (B.Negative_Excess, 0), (B.Relative_Below_One, 0), (B.Negative_Active, 0), (B.Negative_Alpha, 0)));

   function Series (Values : Amounts; Stale : Natural := 0) return F.Observations is
   begin
      return A : F.Observations (Values'Range) do
         for I in A'Range loop
            declare
               Day : constant Market.Collection.Date := Ada.Calendar.Formatting.Image
                 (First + Duration ((I - A'First) * 86_400)) (1 .. 10);
            begin
               A (I) := (Day, Day & "T21:00:00Z", Values (I), I = Stale);
            end;
         end loop;
      end return;
   end Series;

   procedure Emit (V : F.Metric) is
   begin
      Put (if V.Available then " " & V.Value'Image else " NA");
   end Emit;

   procedure Emit (V : B.Metrics) is
   begin
      for Kind in B.Statistic loop
         Emit (V (Kind));
      end loop;
      New_Line;
   end Emit;

   procedure RNG is
      State : R.Generator := R.Initialize (0);
      A : B.Indices (1 .. 7);
      C : B.Indices (1 .. 7);
   begin
      Put ("WORDS");
      for I in 1 .. 8 loop
         Put (R.Next_Word (State)'Image);
      end loop;
      New_Line;
      State := R.Initialize (1);
      Put ("BOUNDED");
      for I in 1 .. 10 loop
         Put (R.Below (State, 2 ** 63 + 1)'Image);
      end loop;
      New_Line;
      State := R.Initialize (4);
      B.Generate (State, B.Circular_Block, 5, 3, A);
      Put ("BLOCK");
      for Index of A loop
         Put (Index'Image);
      end loop;
      New_Line;
      State := R.Initialize (3);
      B.Generate (State, B.Independent, 5, 1, A);
      State := R.Initialize (3);
      B.Generate (State, B.Circular_Block, 5, 1, C);
      pragma Assert (A = C, "one-period block must consume exactly the IID draws");
   end RNG;

   function Paired return S.Source is
     (S.Capture_Paired (1_000, 2_000, Start, Series ((800, 1_040, 910, 1_183, 1_065)),
      Series ((1_820, 2_275, 1_995, 2_613, 2_380)), 252, 252, S.Reject_Stale, 5));

   procedure Experiment (Name : String; Method : B.Sampling_Method; Block : Positive; Seed : R.Word) is
      C : B.Configuration := Base;
      --  Both captured input arrays and the owned source are finalized before
      --  the caller reads any experiment observations.
      function Execute return B.Result is
         Data : constant S.Source := Paired;
      begin
         pragma Assert (S.At_Ordinal (Data, 1).Strategy.Before = 1_000 and then
           S.At_Ordinal (Data, 1).Benchmark.Before = 2_000 and then S.At_Ordinal (Data, 5).Strategy.After = 1_065);
         return B.Run (Data, C, Limits);
      end Execute;
   begin
      C.Method := Method;
      C.Block_Length := Block;
      C.Seed := Seed;
      declare
         E : constant B.Result := Execute;
         Again : constant B.Result := Execute;
      begin
         pragma Assert (B.Identity (E) = B.Identity (Again) and then B.Index_Identity (E) = B.Index_Identity (Again));
         Put_Line (Name & " " & B.Index_Identity (E) & " " & B.Identity (E) & " " & B.Source_Of (E).ID);
         Put ("HIST");
         Emit (B.Historical (E));
         for I in 1 .. C.Replicates loop
            Put ("PATH");
            Emit (B.Replicate (E, I));
         end loop;
         for K in B.Statistic loop
            declare
               Q : constant D.Summary := B.Distribution (E, K);
               CI : constant B.Confidence_Interval := B.Interval (E, K, 1);
            begin
               Put ("DIST " & K'Image & Q.Requested'Image & Q.Available'Image & Q.Unavailable'Image & " " & Q.Insufficient'Image);
               Emit (Q.Minimum);
               Emit (Q.Maximum);
               Emit (Q.Mean);
               Emit (Q.Median);
               Emit (Q.Sample_Deviation);
               for I in C.Percentiles'Range loop
                  Emit (B.Percentile (E, K, I));
               end loop;
               Emit (CI.Lower);
               Emit (CI.Upper);
               New_Line;
               pragma Assert (CI.Kind = K and then CI.Horizon = 5 and then CI.Source_Count = 5 and then
                 CI.Available = Q.Available and then CI.Level = 9_499 and then CI.Block_Length = Block);
            end;
         end loop;
         for I in C.Events'Range loop
            declare
               Q : constant B.Frequency := B.Frequency_At (E, I);
            begin
               Put ("FREQ" & Q.Occurrences'Image & Q.Valid'Image & Q.Unavailable'Image);
               Emit (Q.Fraction);
               New_Line;
            end;
         end loop;
      end;
   end Experiment;

   procedure Exhaustive is
      Data : constant S.Source := S.Capture_Paired
        (100, 200, Start, Series ((80, 88)), Series ((200, 200)), 252, 252, S.Reject_Stale, 2);
      E : constant B.Result := B.Run (Data,
        (0, 0, 0, B.Independent, 4, 2, 1, 33, 252, S.Reject_Stale, 0, True, [], [], []), Limits);
   begin
      Put_Line ("EXHAUSTIVE " & B.Index_Identity (E));
      for I in 1 .. 4 loop
         Put ("PATH");
         Emit (B.Replicate (E, I));
      end loop;
      Put ("MEDIAN");
      Emit (B.Distribution (E, B.Total_Return).Median);
      New_Line;
   end Exhaustive;

   procedure Edge_Cases is
      Stale : constant S.Source := S.Capture (100, Start, Series ((110, 121), 1), 252, S.Allow_Stale, 2);
      Ruin : constant S.Source := S.Capture (100, Start, Series ((110, 0)), 252, S.Reject_Stale, 2);
      Undefined : constant S.Source := S.Capture (100, Start, Series ((0, 100)), 252, S.Reject_Stale, 2);
      Large : constant M.Amount := M.Amount'Last;
      Up : constant S.Source := S.Capture (1, Start, Series ((1 => Large)), 252, S.Reject_Stale, 1);
      Down : constant S.Source := S.Capture (Large, Start, Series ((1 => 1)), 252, S.Reject_Stale, 1);
      Pair_Ruin : constant S.Source := S.Capture_Paired
        (100, 200, Start, Series ((110, 135)), Series ((220, 0)), 252, 252, S.Reject_Stale, 2);
      Pair_Equal : constant S.Source := S.Capture_Paired
        (100, 200, Start, Series ((110, 121)), Series ((220, 242)), 252, 252, S.Reject_Stale, 2);
      C : B.Configuration (0, 1, 1) := (0, 1, 1, B.Independent, 32, 3, 1, 10, 252, S.Reject_Stale,
                                       10_000, True, (1 .. 0 => 0), (1 => 9_000), (1 => (B.Ruined, 0)));
   begin
      pragma Assert (S.Source_Evidence (Undefined).Undefined = 1 and then
        not S.At_Ordinal (Undefined, 2).Strategy.Change.Available);
      declare
         E : constant B.Result := B.Run (Ruin, C, Limits);
         Saw_Ruin, Saw_Survivor : Boolean := False;
         Root : R.Generator := R.Initialize (C.Seed);
      begin
         pragma Assert (B.Interpretation_Of (E) = B.Scenario);
         for I in 1 .. C.Replicates loop
            declare
               V : constant B.Metrics := B.Replicate (E, I);
               Stream : R.Generator := R.Initialize (R.Next_Word (Root));
               Draws : B.Indices (1 .. 3);
               Has_Zero : Boolean := False;
            begin
               B.Generate (Stream, B.Independent, 2, 1, Draws);
               for Index of Draws loop
                  Has_Zero := Has_Zero or Index = 2;
               end loop;
               if Has_Zero then
                  Saw_Ruin := True;
                  pragma Assert (V (B.Terminal_Wealth).Value = 0.0 and then V (B.Total_Return).Value = -1.0
                    and then V (B.Current_Drawdown).Value = 1.0 and then V (B.Ruin).Value = 1.0, "ruin is absorbing");
               else
                  Saw_Survivor := True;
                  pragma Assert (V (B.Ruin).Value = 0.0);
               end if;
            end;
         end loop;
         pragma Assert (Saw_Ruin and then Saw_Survivor and then B.Frequency_At (E, 1).Valid = C.Replicates);
         pragma Assert (B.Distribution (E, B.Sharpe).Insufficient and then not B.Percentile (E, B.Sharpe, 1).Available);
      end;
      declare
         V : constant B.Metrics := B.Historical (B.Run (Pair_Ruin, C, Limits));
         Equal : constant B.Metrics := B.Historical (B.Run (Pair_Equal, C, Limits));
      begin
         pragma Assert (not V (B.Relative_Wealth).Available and then not V (B.Relative_Return).Available
           and then not V (B.Relative_Drawdown).Available and then V (B.Excess_Return).Available);
         pragma Assert (Equal (B.Relative_Wealth).Value = 1.0 and then Equal (B.Excess_Return).Value = 0.0
           and then Equal (B.Tracking_Error).Value = 0.0 and then not Equal (B.Information_Ratio).Available
           and then not Equal (B.Beta).Available and then not Equal (B.Sharpe).Available);
      end;
      C.Horizon := 300;
      C.Replicates := 1;
      declare
         High : constant B.Metrics := B.Replicate (B.Run (Up, C, Limits), 1);
         Low : constant B.Metrics := B.Replicate (B.Run (Down, C, Limits), 1);
      begin
         pragma Assert (not High (B.Terminal_Wealth).Available and then not High (B.Total_Return).Available);
         pragma Assert (not Low (B.Terminal_Wealth).Available and then Low (B.Total_Return).Value = -1.0
           and then Low (B.Ruin).Value = 0.0);
         pragma Assert (B.Historical (B.Run (Down, C, Limits)) (B.Terminal_Wealth).Value > 0.0);
      end;
      C.Horizon := 2;
      C.Stale := S.Allow_Stale;
      pragma Assert (B.Source_Of (B.Run (Stale, C, Limits)).Strategy_Stale = 1);
      pragma Assert (D.Quantile ((1 => 14.0), 12).Value = 14.0 and then
        D.Quantile ((-2.0, -2.0, 4.0, 9.0), 5_000).Value = -2.0 and then
        not D.Quantile (D.Values'(1 .. 0 => 0.0), 12).Available);
      C.Stale := S.Reject_Stale;
      begin
         declare
            E : constant B.Result := B.Run (Undefined, C, Limits);
         begin
            raise Program_Error with "admitted undefined return " & B.Identity (E);
         end;
      exception
         when B.Undefined_Return => null;
      end;
      for Case_No in 1 .. 8 loop
         declare
            Config : B.Configuration := Base;
            Budget : B.Budget := Limits;
         begin
            case Case_No is
               when 1 => Config.Horizon := 6;
               when 2 => Config.Confidence (1) := 10_000;
               when 3 => Config.Block_Length := 0;
               when 4 => Config.Replicates := 0;
               when 5 => Config.Events (3).Threshold := 10_001;
               when 6 => Budget.Distribution_Cells := 1;
               when 7 => Budget.Samples := 159;
               when 8 =>
                  Config.Replicates := Natural'Last;
                  Budget.Replicates := Natural'Last;
                  Budget.Retained := Natural'Last;
               when others => raise Program_Error;
            end case;
            declare
               E : constant B.Result := B.Run (Paired, Config, Budget);
            begin
               raise Program_Error with "invalid experiment " & B.Identity (E);
            end;
         exception
            when B.Invalid_Configuration => pragma Assert (Case_No <= 5);
            when S.Limit_Exceeded => pragma Assert (Case_No >= 6);
         end;
      end loop;
      for Case_No in 1 .. 9 loop
         declare
            Items : F.Observations := Series ((110, 121), (if Case_No = 1 then 1 else 0));
            Other : F.Observations := Items;
         begin
            case Case_No is
               when 2 => Items (2).At_Time := Items (1).At_Time;
               when 3 => Items (1).Day := "2024-02-30";
               when 4 => Items (1).Equity := -1;
               when 7 => Other (2).At_Time := "2024-01-02T21:01:00Z";
               when 8 => Other (1).Day := "2024-01-02";
               when others => null;
            end case;
            declare
               Data : constant S.Source := (if Case_No in 6 .. 9 then
                 S.Capture_Paired (100, 100, Start, Items, Other (1 .. (if Case_No = 9 then 1 else 2)),
                                   252, (if Case_No = 6 then 365 else 252), S.Reject_Stale, 2)
                 else S.Capture (100, Start, Items, 252, S.Reject_Stale, (if Case_No = 5 then 1 else 2)));
            begin
               raise Program_Error with "invalid evidence " & S.Source_Evidence (Data).ID;
            end;
         exception
            when S.Stale_Source => pragma Assert (Case_No = 1);
            when S.Invalid_Source => pragma Assert (Case_No in 2 .. 4 | 6 .. 9);
            when S.Limit_Exceeded => pragma Assert (Case_No = 5);
         end;
      end loop;
   end Edge_Cases;
begin
   RNG;
   Experiment ("IID", B.Independent, 1, 271_828);
   Experiment ("ONE", B.Circular_Block, 1, 271_828);
   Experiment ("BLOCK3", B.Circular_Block, 3, 271_828);
   Experiment ("OTHER", B.Circular_Block, 3, 271_829);
   Exhaustive;
   if Ada.Command_Line.Argument_Count = 0 then
      Edge_Cases;
   end if;
   Put_Line ("ADMISSION_OK");
end Test_Statistics;