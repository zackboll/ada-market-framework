--  SPDX-License-Identifier: Apache-2.0
--  Synthetic assertions and oracle output (overfitting-diagnostics.md).
--  No arguments runs checks. Sessions, candidates, blocks and Boolean matrix
--  retention select a Linux profile. One argument selects an isolated
--  regression (tie, tiny, stale, drawdown). Nonzero on failed qualification.

with Ada.Calendar.Formatting;
with Ada.Calendar.Arithmetic;
with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces;
with GNAT.SHA256;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Collection;
with Market.Validation.Statistics.Overfitting.CSCV;
with Market.Validation.Statistics.Distributions;
with Market.Validation.Statistics.Multiple_Testing;
with Market.Validation.Statistics.Inference;
with Market.Validation.Statistics.Trials;

procedure Test_Overfitting is
   package S renames Market.Validation.Statistics;
   package T renames S.Trials;
   package F renames S.Performance;
   package I renames S.Inference;
   package M renames S.Multiple_Testing;
   package O renames S.Overfitting;
   package C renames O.CSCV;
   subtype Real is F.Ratio;
   subtype Amount is Market.Backtest.Money.Amount;
   use type Real, Amount, Interfaces.Unsigned_64, I.Reason, T.Basis;
   use Ada.Calendar.Arithmetic;
   type Curve is array (Positive range <>) of Amount;
   D : constant S.Digest := (others => 'b');
   Funding : constant Market.Collection.Timestamp := "2024-01-01T14:30:00Z";
   Max : constant C.Limits := (64, 100_000, 100_000, 200_000_000, 20_000_000_000, 200_000);
   Budget : constant T.Limits := (4096, 4096, 1_000_000);
   P : constant O.Pair_Budget := (40_000, 50_000_000, 40_000);
   A : constant Curve := [1100, 990, 1188, 1188, 1330, 1197, 1556, 1556];
   B : constant Curve := [900, 990, 891, 980, 882, 970, 873, 960];
   E : constant Curve := [750, 625, 750, 1100, 980, 930, 1220, 1250];
   Flat : constant Curve (1 .. 8) := [others => 1000];

   function Observations (X : Curve) return F.Observations is
      Start : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Time_Of (2024, 1, 1);
   begin
      return V : F.Observations (X'Range) do
         for J in X'Range loop
            declare
               Day : constant String := Ada.Calendar.Formatting.Image (Start + Day_Count (J - 1)) (1 .. 10);
            begin
               V (J) := (Day, Day & "T21:00:00Z", X (J), J = 2);
            end;
         end loop;
      end return;
   end Observations;
   function Make (X : Curve; Ord : Positive; Initial : Amount := 1000) return T.Trial is
      ID : constant S.Digest := GNAT.SHA256.Digest (Ord'Image);
   begin
      return (T.Own ("fixture"), T.Own ("1"), T.Own ("oracle"), ID, ID, D, D, D, D, T.Recorded,
              T.Sources.To_Holder (S.Capture (Initial, Funding, Observations (X), 252, S.Allow_Stale, 4096)),
              T.Reports.Empty_Holder);
   end Make;
   function Family (X, Y, Z : Curve; Extra : Natural := 7) return T.Family is
      R : T.Register := [Make (X, 1), Make (Y, 2), Make (Z, 3), Make (A, 4)];
   begin
      R (4).State := T.Excluded;
      R (4).Data.Clear;
      return T.Admit (R, (if Extra = 0 then T.Complete else T.Historical), Extra, T.Absolute_Return, Budget);
   end Family;
   procedure Close (Actual, Expected : Real; Label : String) is
   begin
      pragma Assert (abs (Actual - Expected) < 1.0E-12, Label);
   end Close;

   procedure Check_Normal is
      X, Previous : Real := 0.0;
   begin
      for J in -100 .. 100 loop
         X := Real (J) / 10.0;
         pragma Assert (I.CDF (X) >= Previous and I.CDF (X) = I.Survival (-X));
         Previous := I.CDF (X);
         Put_Line ("normal " & X'Image & I.Survival (X)'Image);
      end loop;
      for Value of S.Distributions.Values'[1.0E-300, 1.0E-25, 0.001, 0.5, 0.99, Real'Adjacent (1.0, 0.0)] loop
         X := I.Quantile (Value);
         Close (I.CDF (X) / Value, 1.0, "normal roundtrip");
         Put_Line ("quantile" & Value'Image & " " & X'Image);
      end loop;
      for Value of S.Distributions.Values'[-1.0, 0.0, 1.0, 2.0] loop
         begin
            X := I.Quantile (Value);
            raise Program_Error;
         exception
            when S.Invalid_Source => null;
         end;
      end loop;
   end Check_Normal;

   procedure Nonfinite is
      Zero : Real := 0.0 with Volatile;
      procedure Reject (Bad : Real) is
      begin
         begin
            raise Program_Error with I.CDF (Bad)'Image;
         exception
            when S.Invalid_Source => null;
         end;
         begin
            raise Program_Error with I.Quantile (Bad)'Image;
         exception
            when S.Invalid_Source => null;
         end;
         begin
            raise Program_Error with M.Adjust ([(1, M.Caller_Test, (True, Bad))], 1, M.BH, 0.05, 1).ID;
         exception
            when S.Invalid_Source => null;
         end;
      end Reject;
   begin
      Reject (1.0 / Zero);
      Reject (Zero / Zero);
   end Nonfinite;

   procedure Corrections is
      Inputs : M.Tests := [(8, M.Caller_Test, (True, 0.04)), (6, M.Caller_Test, (True, 0.01)),
                           (2, M.Caller_Test, (True, 0.011)), (7, M.Caller_Test, (True, 0.04)),
                           (1, M.Caller_Test, (True, 0.0)), (5, M.Caller_Test, (True, 1.0)),
                           (3, M.Caller_Test, (False, others => <>))];
   begin
      for Rule in M.Method loop
         declare
            R : constant M.Report := M.Adjust (Inputs, 9, Rule, 0.05, 9);
         begin
            pragma Assert (R.Additional = 2 and R.Missing = 1 and R.Available = 6);
            pragma Assert (not R.Rows (7).Adjusted.Available and not R.Rows (7).Reject);
            case Rule is
               when M.Bonferroni => Close (R.Rows (2).Adjusted.Value, 0.09, "missing burden");
               when M.Holm => Close (R.Rows (3).Adjusted.Value, 0.08, "Holm maximum");
               when M.BH => Close (R.Rows (2).Adjusted.Value, 0.033, "BH minimum");
               when others => null;
            end case;
            for J in 1 .. 6 loop
               pragma Assert (R.Rows (J).Input.ID = Inputs (J).ID);
               Put_Line ("adjust " & Rule'Image & Inputs (J).ID'Image & R.Rows (J).Adjusted.Value'Image);
            end loop;
         end;
      end loop;
      for J in 1 .. 4 loop
         begin
            if J = 3 then
               Inputs (1).Raw := (True, -0.1);
            elsif J = 4 then
               Inputs (1) := Inputs (2);
            end if;
            declare
               R : constant M.Report := M.Adjust (Inputs, (if J = 1 then 6 else 9), M.BH,
                                                  (if J = 2 then 1.0 else 0.05), 9);
            begin
               raise Program_Error;
            end;
         exception
            when S.Invalid_Source => null;
         end;
      end loop;
   end Corrections;

   procedure Diagnostics is
      Data : constant T.Family := Family (A, B, E);
      R : constant I.Estimate := I.PSR (Data, 1, 0.02);
      H : constant I.Sensitivity := I.Deflate (Data, 1, [1, 3, 10]);
      Pairs : constant O.Dependence := O.Compare (Data, 0.5, True, P);
      CV : constant C.Report := C.Run (Data, 4, C.Average, [0, 10_000, 20_000], Max);
      Report : constant C.Selection_Report := C.Combine (Data, H, Pairs, CV, M.Holm, 0.05, 12);
      Masks : constant array (1 .. 6) of Interfaces.Unsigned_64 := [3, 5, 9, 6, 10, 12];
   begin
      pragma Assert (T.Counts (Data).Executed = 3 and T.Counts (Data).Skipped = 1, "exclusion accounting");
      pragma Assert (H.Available = 3 and H.Family.Declared = 10 and H.Conditional, "trial burden");
      Close (R.Sample.Pearson.Value, 1.988676899942826, "Pearson");
      Close (R.Probability.Value, 0.889062838995564, "period PSR");
      Close (H.Cases (3).Null_Sharpe.Value, 0.36172488900493666, "null maximum");
      Close (H.Cases (1).DSR.Value, H.Unadjusted.Probability.Value, "prespecified");
      pragma Assert (R.Stale = 1 and R.Count = 8 and H.Cases (3).DSR.Value < H.Cases (2).DSR.Value);
      pragma Assert (Report.Corrections.Declared = 10 and Report.Corrections.Additional = 7);
      pragma Assert (CV.Rows.Last_Index = 6, "both orientations");
      pragma Assert (CV.Rows (1).Winner = 3 and CV.Rows (2).Winner = 1, "training only");
      pragma Assert (CV.Rows (4).Rank = 1.0, "worst first");
      pragma Assert (CV.Below = 2 and CV.Median = 4 and CV.PBO.Value = 1.0);
      pragma Assert (CV.ID = C.Run (Family (A, B, E), 4, C.Average, [0, 10_000, 20_000], Max).ID);
      pragma Assert (CV.ID /= C.Run (Data, 4, C.Sharpe, [], Max).ID);
      for J in Masks'Range loop
         declare
            X : constant C.Split := CV.Rows.Element (J);
         begin
            pragma Assert (Masks (J) = X.Mask);
            Put_Line ("split" & X.Mask'Image & X.Winner'Image & " " & X.Training'Image & " " & X.Testing'Image &
                      X.Rank'Image & X.Omega'Image & " " & X.Logit'Image);
         end;
      end loop;
      for J in 1 .. 3 loop
         declare
            X : constant I.Estimate := I.PSR (Data, J, 0.02);
            Y : constant I.Moments := X.Sample;
            V : constant O.Pair := Pairs.Matrix.Element (J);
         begin
            Put_Line ("psr" & J'Image & " " & Y.Mean.Value'Image & Y.Variance.Value'Image &
                      " " & Y.M3.Value'Image & Y.M4.Value'Image & " " & Y.Skewness.Value'Image &
                      Y.Pearson.Value'Image & " " & Y.Sharpe.Value'Image & " " & Y.Annualized.Value'Image &
                      X.Sampling_Variance.Value'Image & " " & X.Z.Value'Image & X.Probability.Value'Image &
                      X.P_Value.Value'Image & " " & Y.Lag_One.Value'Image);
            Put_Line ("pair" & V.Left'Image & V.Right'Image & " " & V.Covariance.Value'Image & " " & V.Correlation.Value'Image);
            Put_Line ("dsr" & H.Cases (J).Effective'Image & H.Variance.Value'Image & H.Cases (J).Null_Sharpe.Value'Image &
                      H.Cases (J).DSR.Value'Image);
         end;
      end loop;
      for J in 1 .. 8 loop
         declare
            L : C.Limits := Max;
            Blocks : Positive := 4;
         begin
            case J is
               when 1 => L.Splits := 5;
               when 2 => L.Records := 5;
               when 3 => L.Evaluations := 35;
               when 4 => L.Observations := 143;
               when 5 => L.Workspace := 5;
               when 6 => L.Blocks := 3;
               when 7 => Blocks := 5;
               when others => Blocks := 6;
            end case;
            declare
               X : constant C.Report := C.Run (Data, Blocks, C.Average, [], L);
            begin
               raise Program_Error;
            end;
         exception
            when S.Limit_Exceeded => pragma Assert (J <= 6);
            when S.Invalid_Source => pragma Assert (J > 6);
         end;
      end loop;
   end Diagnostics;

   procedure Edge_Cases is
      Data : constant T.Family := Family (Flat, A, A);
      Pairs : constant O.Dependence := O.Compare (Data, 0.95, True, P);
      R : constant C.Report := C.Run (Data, 4, C.Sharpe, [], Max);
      Tied : constant C.Report := C.Run (Family (A, A, A), 4, C.Average, [], Max);
      Tiny : constant Amount := 10 ** 31;
      Near : constant T.Family := T.Admit
        ([Make ([Tiny + 1, Tiny + 2, Tiny + 3, Tiny + 4], 1, Tiny)], T.Complete, 0, T.Absolute_Return, Budget);
      Zero : constant T.Family := T.Admit
        ([Make ([11000, 9900, 10890, 9801], 1, 10000)], T.Complete, 0, T.Absolute_Return, Budget);
      Normal_Moments : constant T.Family := T.Admit
        ([Make ([1000, 1000, 1000, 1000, 1100, 990], 1)], T.Complete, 0, T.Absolute_Return, Budget);
      Inputs : T.Register := [Make (A, 1), Make (B, 2)];
   begin
      pragma Assert (Pairs.Identical = 1 and Pairs.Undefined = 2 and Pairs.Above = 1);
      Close (I.PSR (Normal_Moments, 1, 0.0).Sample.Pearson.Value, 3.0, "normal fourth moment");
      Close (I.PSR (Normal_Moments, 1, 0.0).Sample.Skewness.Value, 0.0, "symmetry");
      --  Two-point samples with three identical returns r and one r+d
      --  have D=(1-S/sqrt(3))**2. Probe around its double root at the
      --  representational boundary, not a made-up denominator floor.
      declare
         Rejected : Boolean := False;
      begin
         for J in -20 .. 20 loop
            declare
               Last : constant Amount := 2_898_647_742_585_528_607_143 + Amount (J) * 10 ** 10;
               X : constant T.Family := T.Admit
                 ([Make ([2 * 10 ** 20, 4 * 10 ** 20, 8 * 10 ** 20, Last], 1, 10 ** 20)],
                  T.Complete, 0, T.Absolute_Return, Budget);
               Y : constant I.Estimate := I.PSR (X, 1, 0.0);
            begin
               if Y.Status = I.Invalid_Variance then
                  pragma Assert (not Y.Probability.Available and not Y.P_Value.Available);
                  Rejected := True;
               end if;
            end;
         end loop;
         pragma Assert (Rejected, "nonpositive representable D");
      end;
      pragma Assert (R.Successful = 0 and not R.PBO.Available, "undefined split");
      pragma Assert (Tied.Uninformative and Tied.Median = 6 and Tied.PBO.Value = 1.0
                     and Tied.Rows (1).Winner = 1 and Tied.Rows (1).Training_Ties = 3
                     and Tied.Rows (1).Testing_Ties = 3 and Tied.Frequency.Element (1) = 6);
      pragma Assert (I.PSR (Data, 1, 0.0).Status = I.Constant_Returns);
      pragma Assert (I.PSR (Data, 2, 0.0, 9).Status = I.Too_Short);
      pragma Assert (I.PSR (Near, 1, 0.0).Sample.Variance.Value > 0.0);
      pragma Assert (I.PSR (Zero, 1, 0.0).Probability.Value = 0.5);
      for J in 1 .. 3 loop
         declare
            Limits : O.Pair_Budget := P;
         begin
            case J is
               when 1 => Limits.Pairs := 2;
               when 2 => Limits.Cells := 2;
               when others => Limits.Observations := 23;
            end case;
            raise Program_Error with O.Compare (Data, 0.9, True, Limits).ID;
         exception
            when S.Limit_Exceeded => null;
         end;
      end loop;
      declare
         Absent : constant T.Family := Family (A, B, [0, 0, 0, 0, 0, 0, 0, 0]);
      begin
         pragma Assert (T.Counts (Absent).Missing = 1 and I.PSR (Absent, 3, 0.0).Status = I.Missing_Returns);
         raise Program_Error with C.Run (Absent, 4, C.Average, [], Max).ID;
      exception
         when S.Invalid_Source => null;
      end;
      begin
         raise Program_Error with I.Deflate (Data, 1, [11]).ID;
      exception
         when S.Invalid_Source => null;
      end;
      Inputs (1).Data.Replace_Element (S.Capture_Paired
        (1000, 1000, Funding, Observations (A), Observations (B), 252, 252, S.Allow_Stale, 8));
      declare
         Active : constant T.Family := T.Admit (Inputs (1 .. 1), T.Subset, 0, T.Active_Return, Budget);
      begin
         Close (T.Value (Active, 1, 1), 0.2, "active");
         pragma Assert (I.PSR (Active, 1, 0.0).Definition = T.Active_Return);
      end;
      Inputs (2).Data.Replace_Element (S.Capture (1000, Funding, Observations (B), 365, S.Allow_Stale, 8));
      begin
         declare
            Bad : constant T.Family := T.Admit (Inputs, T.Unknown, 0, T.Absolute_Return, Budget);
         begin
            raise Program_Error;
         end;
      exception
         when S.Invalid_Source => null;
      end;
      declare
         Changed : F.Observations := Observations (A);
      begin
         Changed (2).At_Time := "2024-01-02T21:01:00Z";
         Inputs (2).Data.Replace_Element (S.Capture (1000, Funding, Changed, 252, S.Allow_Stale, 8));
         raise Program_Error with T.Counts (T.Admit (Inputs, T.Complete, 0, T.Absolute_Return, Budget)).ID;
      exception
         when S.Invalid_Source => null;
      end;
      Inputs (2).Data.Clear;
      Inputs (2).State := T.Summary_Only;
      declare
         Missing : constant T.Family := T.Admit (Inputs, T.Unknown, 0, T.Absolute_Return, Budget);
         Result : constant I.Sensitivity := I.Deflate (Missing, 1, [2]);
      begin
         pragma Assert (Result.Cases (1).Status = I.Missing_Null and Result.Family.Missing = 1);
         declare
            Bad : constant C.Report := C.Run (Missing, 4, C.Sharpe, [], Max);
         begin
            raise Program_Error;
         end;
      exception
         when S.Invalid_Source => null;
      end;
   end Edge_Cases;

   --  Keep the two paths separate even where a half has identical returns.
   procedure Partitions (Tiny : Boolean) is
      use type C.Validity;
      N : constant Amount := 2 ** 40;
      Masks : constant array (1 .. 6) of Interfaces.Unsigned_64 := [3, 5, 9, 6, 10, 12];
      Tiny_Winners : constant array (1 .. 6) of Positive := [2, 2, 1, 2, 1, 1];

      function Score (Name : String; Initial : Amount; Left, Right : Curve; Basis : T.Basis) return C.Report is
         Items : T.Register := [Make (Left, 1, Initial), Make (Right, 2, Initial)];
         Benchmark : constant Curve (Left'Range) := [others => Initial];
      begin
         if Basis = T.Active_Return then
            for J in Items'Range loop
               Items (J).Data.Replace_Element (S.Capture_Paired
                 (Initial, Initial, Funding, Observations (if J = 1 then Left else Right),
                  Observations (Benchmark), 252, 252, S.Allow_Stale, 8));
            end loop;
         end if;
         declare
            Data : constant T.Family := T.Admit (Items, T.Complete, 0, Basis, Budget);
            R : constant C.Report := C.Run (Data, 4, C.Sharpe, [], Max);
            Key : constant String := Name & "_" & Basis'Image;
         begin
            Put_Line ("coverage " & Key & R.Successful'Image & R.Below'Image & R.Median'Image & R.Above'Image &
                      (if R.PBO.Available then R.PBO.Value'Image else " NA"));
            for X of R.Rows loop
               Put_Line ("sharpe " & Key & X.Mask'Image & X.Winner'Image & X.Training_Ties'Image &
                         X.Testing_Ties'Image & X.Rank'Image & " " & X.Training'Image & " " & X.Testing'Image);
            end loop;
            return R;
         end;
      end Score;

      procedure Same_Training (Original, Changed : C.Report) is
         X : constant C.Split := Original.Rows.Element (6);
         Y : constant C.Split := Changed.Rows.Element (6);
      begin
         --  Mask 12 starts from the unchanged second close. Only the
         --  complementary first close was perturbed in each experiment.
         pragma Assert (Original.Successful = 6 and Changed.Successful = 6 and X.Mask = 12 and Y.Mask = 12);
         pragma Assert (X.Training = Y.Training and X.Training_Ties = Y.Training_Ties and
                        X.Winner = Y.Winner, "held-out perturbation");
      end Same_Training;

      procedure Check (R : C.Report) is
      begin
         pragma Assert (R.Attempted = 6 and R.Successful = 6 and R.PBO.Available, "Sharpe coverage");
         for J in Masks'Range loop
            declare
               X : constant C.Split := R.Rows.Element (J);
            begin
               pragma Assert (X.Mask = Masks (J) and X.Status = C.Valid);
               if Tiny then
                  pragma Assert (X.Winner = Tiny_Winners (J) and X.Training_Ties = 1 and
                                 X.Testing_Ties = 1 and X.Rank = 1.0, "tiny Sharpe ranks");
               else
                  pragma Assert (X.Winner = (if J = 1 then 2 else 1) and
                                 X.Training_Ties = (if J = 6 then 2 else 1) and
                                 X.Testing_Ties = (if J = 1 then 2 else 1) and
                                 X.Rank = (if J = 1 then 1.5 elsif J = 6 then 1.0 else 2.0),
                                 "partition-local Sharpe");
               end if;
            end;
         end loop;
         if Tiny then
            pragma Assert (R.Below = 6 and R.Median = 0 and R.Above = 0 and R.PBO.Value = 1.0);
         else
            pragma Assert (R.Below = 1 and R.Median = 1 and R.Above = 4 and R.PBO.Value = 1.0 / 3.0);
         end if;
      end Check;
   begin
      for Basis in T.Basis loop
         if Tiny then
            declare
               Other : constant Curve := [N + N / 8, N, N + N / 16, N - N / 16];
               R : constant C.Report := Score ("tiny", N, [N + N / 16, N, N + 1, N + 2], Other, Basis);
               Changed : constant C.Report := Score ("changed", N, [N + N / 2 ** 20, N, N + 1, N + 2], Other, Basis);
            begin
               Check (R);
               Check (Changed);
               Same_Training (R, Changed);
            end;
         else
            declare
               Other : constant Curve := [10_700, 10_000, 10_100, 10_302];
               R : constant C.Report := Score ("tie", 10_000, [10_600, 10_000, 10_100, 10_302], Other, Basis);
               Changed : constant C.Report := Score ("moved", 10_000, [10_500, 10_000, 10_100, 10_302], Other, Basis);
            begin
               Check (R);
               Same_Training (R, Changed);
            end;
            Check (Score ("multi", 10_000, [10600, 10000, 10400, 10000, 10100, 10302, 10100, 10403],
                          [10700, 10000, 10800, 10000, 10100, 10302, 10100, 10403], Basis));
            Check (Score ("wide", 10_000 * N * N, [10600 * N * N, 10000 * N * N, 10100 * N * N, 10302 * N * N],
                          [10700 * N * N, 10000 * N * N, 10100 * N * N, 10302 * N * N], Basis));
         end if;
      end loop;
   end Partitions;

   procedure Sharpe_Limits is
      --  The last two returns of the first trial are genuinely constant.
      --  Only masks 3 and 12 are invalid. No full-coverage PBO is available.
      Data : constant T.Family := T.Admit
        ([Make ([10600, 10000, 10100, 10201], 1, 10000), Make ([10700, 10000, 10100, 10302], 2, 10000)],
         T.Complete, 0, T.Absolute_Return, Budget);
      Limits : C.Limits := (4, 6, 6, 24, 48, 14);
      Result : constant C.Report := C.Run (Data, 4, C.Sharpe, [], Limits);
      use type C.Validity;
   begin
      pragma Assert (Result.Successful = 4 and not Result.PBO.Available);
      for X of Result.Rows loop
         pragma Assert ((X.Status = C.Undefined_Score) = (X.Mask in 3 | 12));
      end loop;
      Limits.Workspace := 13;
      begin
         raise Program_Error with C.Run (Data, 4, C.Sharpe, [], Limits).ID;
      exception
         when S.Limit_Exceeded => null;
      end;
      Limits.Workspace := 6;
      pragma Assert (C.Run (Data, 4, C.Average, [], Limits).Successful = 6);
   end Sharpe_Limits;

   procedure Stale_Policies is
      use type S.Stale_Policy;
      Clean : F.Observations := Observations (A);
      Items : T.Register := [Make (A, 1), Make (A, 2), Make (A, 3), Make (A, 4)];
      function Capture (Kind : T.Basis; Policy : S.Stale_Policy; Rows : F.Observations) return S.Source is
        (if Kind = T.Absolute_Return then S.Capture (1000, Funding, Rows, 252, Policy, 8)
         else S.Capture_Paired (1000, 1000, Funding, Rows, Clean, 252, 252, Policy, 8));
   begin
      Clean (2).Stale := False;
      Items (1).State := T.Excluded;
      Items (2).State := T.Summary_Only;
      Items (1).Data.Clear;
      Items (2).Data.Clear;
      for Kind in T.Basis loop
         for Left in S.Stale_Policy loop
            Items (3).Data.Replace_Element (Capture (Kind, Left, Clean));
            for Right in S.Stale_Policy loop
               Items (4).Data.Replace_Element (Capture (Kind, Right, Clean));
               declare
                  Accepted : Boolean := False;
               begin
                  begin
                     Accepted := T.Counts (T.Admit (Items, T.Subset, 0, Kind, Budget)).Aligned = 2;
                  exception
                     when S.Invalid_Source => pragma Assert (Left /= Right);
                  end;
                  pragma Assert (Accepted = (Left = Right), "common stale policy");
               end;
            end loop;
         end loop;
         Items (3).Data.Replace_Element (Capture (Kind, S.Allow_Stale, Clean));
         Items (4).Data.Replace_Element (Capture (Kind, S.Allow_Stale, Observations (A)));
         pragma Assert (T.Counts (T.Admit (Items, T.Subset, 0, Kind, Budget)).Aligned = 2);
         begin
            raise Program_Error with S.Source_Evidence (Capture (Kind, S.Reject_Stale, Observations (A))).ID;
         exception
            when S.Stale_Source => null;
         end;
      end loop;
   end Stale_Policies;

   procedure Drawdowns is
      function Identity (X : Curve; Display_Only : Boolean := False) return T.Accounting is
         Item : T.Trial := Make (X, 1, 1000);
         R : Market.Backtest.Portfolios.Report;
      begin
         Item.State := T.Summary_Only;
         Item.Data.Clear;
         R.Final.Cash := 1100;
         R.Final.Equity := 1100;
         R.Metrics := F.Analyze (1000, Funding, Observations (X), 252);
         if Display_Only then
            R.Metrics.Maximum_Drawdown.Magnitude := Real'Adjacent (R.Metrics.Maximum_Drawdown.Magnitude, 1.0);
         end if;
         Item.Summary.Replace_Element (R);
         return T.Counts (T.Admit ([Item], T.Complete, 0, T.Absolute_Return, Budget));
      end Identity;
      Early : constant T.Accounting := Identity ([1100, 990, 1100, 1100]);
      Late : constant T.Accounting := Identity ([1100, 1100, 990, 1100]);
      Peak : constant T.Accounting := Identity ([1000, 1100, 990, 1100]);
      None : constant T.Accounting := Identity ([1000, 1100, 1100, 1100]);
      Again : constant T.Accounting := Identity ([1100, 1100, 990, 1100]);
      Rounded : constant T.Accounting := Identity ([1100, 1100, 990, 1100], True);
   begin
      pragma Assert (Early.ID /= Late.ID and Early.Matrix_ID /= Late.Matrix_ID, "drawdown trough identity");
      pragma Assert (Peak.ID /= Late.ID and Peak.Matrix_ID /= Late.Matrix_ID, "drawdown peak identity");
      pragma Assert (None.ID /= Late.ID and None.Matrix_ID /= Late.Matrix_ID, "drawdown presence");
      pragma Assert (Again.ID = Late.ID and Again.Matrix_ID = Late.Matrix_ID and
                     Rounded.ID = Late.ID and Rounded.Matrix_ID = Late.Matrix_ID);
      --  Independent length-framed SHA-256 vectors pin the Boolean frame
      --  even when no timestamps follow, and the order for an actual loss.
      pragma Assert (None.ID = "d1f2bfd62d19d08a4364adee6111188ff715f24fd816cb157dea9fdd7e5e50b7",
                     "drawdown discriminant");
      pragma Assert (Late.ID = "0abab26c501d84104cb5922196cc19a1c296fceedc737df8c8a3835192658a01",
                     "drawdown serialization");
   end Drawdowns;

   procedure Profile is
      use Ada.Command_Line;
      L : constant Positive := Positive'Value (Argument (1));
      N : constant Positive := Positive'Value (Argument (2));
      Blocks : constant Positive := Positive'Value (Argument (3));
      Retain : constant Boolean := Boolean'Value (Argument (4));
      Inputs : T.Register (1 .. N);
      Tests : M.Tests (1 .. 4096);
      X : Curve (1 .. L);
      Sorting : aliased Duration;
      Start : constant Time := Clock;
   begin
      for J in Inputs'Range loop
         for K in X'Range loop
            X (K) := 1000 + Amount ((J * K + K * K) mod 401);
         end loop;
         Inputs (J) := Make (X, J);
      end loop;
      for J in Tests'Range loop
         Tests (J) := (J, M.Caller_Test, (True, Real (J) / 4096.0));
      end loop;
      declare
         Data : constant T.Family := T.Admit (Inputs, T.Complete, 0, T.Absolute_Return, Budget);
         T1 : constant Time := Clock;
         H : constant I.Sensitivity := I.Deflate (Data, 1, [1, N]);
         T2 : constant Time := Clock;
         Pairs : constant O.Dependence := O.Compare (Data, 0.9, Retain, P);
         T3 : constant Time := Clock;
         R : constant C.Report := C.Run (Data, Blocks, C.Sharpe, [500, 19_500], Max, Sorting'Access);
         T4 : constant Time := Clock;
         Tests_Result : constant M.Report := M.Adjust (Tests, 4096, M.BY_Method, 0.05, 4096);
         T5 : constant Time := Clock;
         Bytes : constant Natural := (R'Size + H'Size + Pairs'Size + Tests_Result'Size +
           R.Rows.Last_Index * C.Split'Size + Pairs.Matrix.Last_Index * O.Pair'Size + N * Natural'Size +
           R.Points.Last_Index * C.Percentile'Size + 2 * I.Scenario'Size + 4096 * M.Decision'Size) / 8;
      begin
         Put_Line (N'Image & L'Image & Blocks'Image & " " & Retain'Image & T.Counts (Data).Cells'Image &
           Pairs.Total'Image & R.Attempted'Image & R.Evaluations'Image & To_Duration (T1 - Start)'Image &
           To_Duration (T2 - T1)'Image & To_Duration (T3 - T2)'Image & To_Duration (T4 - T3)'Image & Sorting'Image &
           To_Duration (T5 - T4)'Image & To_Duration (T5 - Start)'Image & Bytes'Image & " " &
           GNAT.SHA256.Digest (R.ID & H.ID & Pairs.ID & Tests_Result.ID));
      end;
   end Profile;
begin
   if Ada.Command_Line.Argument_Count = 1 then
      declare
         Name : constant String := Ada.Command_Line.Argument (1);
      begin
         if Name = "tie" or Name = "tiny" then
            Partitions (Name = "tiny");
         elsif Name = "stale" then
            Stale_Policies;
         elsif Name = "drawdown" then
            Drawdowns;
         else
            raise Program_Error;
         end if;
      end;
   elsif Ada.Command_Line.Argument_Count > 0 then
      Profile;
   else
      Check_Normal;
      Nonfinite;
      Corrections;
      Diagnostics;
      Edge_Cases;
      Partitions (False);
      Partitions (True);
      Sharpe_Limits;
      Stale_Policies;
      Drawdowns;
   end if;
end Test_Overfitting;
