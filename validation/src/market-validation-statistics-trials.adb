--  SPDX-License-Identifier: Apache-2.0

with GNAT.SHA256;
with Ada.Numerics.Big_Numbers.Big_Integers;

package body Market.Validation.Statistics.Trials is
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   subtype Amount is Backtest.Money.Amount;
   package Exact is new Big.Signed_Conversions (Amount);
   function Q (X : Amount) return Big.Valid_Big_Integer renames Exact.To_Big_Integer;
   use type Big.Big_Integer, Amount, Real;
   use Ada.Strings.Unbounded;

   function Counts (Item : Family) return Accounting is (Item.Info);
   function Row (Item : Family; Ordinal : Positive) return Trial is (Item.Data (Ordinal).Raw);
   function Original (Item : Family; Index : Positive) return Positive is (Item.Selected.Element (Index));
   function Path_ID (Item : Family; Index : Positive) return Digest is
     (Item.Data (Original (Item, Index)).Path);
   function Value (Item : Family; Ordinal, Session : Positive;
                   Centered : Boolean := False) return Real is
     (if Centered then Item.Data (Ordinal).Deviations.Element (Session)
      else Item.Data (Ordinal).Values.Element (Session));

   function Canonical (X : Real) return String is
      type Mantissa is range -(2 ** 126) .. 2 ** 126;
   begin
      if X not in -Real'Last .. Real'Last then
         raise Invalid_Source with "nonfinite";
      elsif X = 0.0 then
         return "0";
      end if;
      return Real'Exponent (X)'Image & ":" & Mantissa (Real'Scaling (Real'Fraction (X), Real'Machine_Mantissa))'Image;
   end Canonical;

   --  Difference of ratios, not difference of rounded returns. A bounded
   --  fast path covers ordinary equity. Active differences can require four
   --  37-digit coefficients before cancellation.
   function Difference (A, B : Period_Return) return Real is
      Bound : constant Amount := 10 ** 18;
   begin
      if A.After <= Bound and A.Before <= Bound and B.After <= Bound and B.Before <= Bound then
         return Real (A.After * B.Before - B.After * A.Before) / Real (A.Before * B.Before);
      end if;
      return Real'Value (Big.To_String (Q (A.After) * Q (B.Before) - Q (B.After) * Q (A.Before))) /
        (Real (A.Before) * Real (B.Before));
   end Difference;

   function Active_Difference (A, B : Observation) return Real is
      function Num (X : Observation) return Big.Valid_Big_Integer is
        (Q (X.Strategy.After) * Q (X.Benchmark.Before) - Q (X.Benchmark.After) * Q (X.Strategy.Before));
      function Den (X : Observation) return Big.Valid_Big_Integer is
        (Q (X.Strategy.Before) * Q (X.Benchmark.Before));
   begin
      return Real'Value (Big.To_String (Num (A) * Den (B) - Num (B) * Den (A))) /
        Real'Value (Big.To_String (Den (A) * Den (B)));
   end Active_Difference;

   function Return_Difference (Item : Family; Ordinal, Session, Anchor : Positive) return Real is
      X : Cached renames Item.Data (Ordinal);
   begin
      if Positive'Max (Session, Anchor) > X.Values.Last_Index then
         raise Constraint_Error with "unavailable period";
      elsif Session = Anchor then
         return 0.0;
      end if;
      declare
         S : Source renames X.Raw.Data.Constant_Reference.Element.all;
         A : constant Observation := At_Ordinal (S, Session);
         B : constant Observation := At_Ordinal (S, Anchor);
      begin
         return (if Item.Info.Definition = Absolute_Return then Difference (A.Strategy, B.Strategy)
                 else Active_Difference (A, B));
      end;
   end Return_Difference;

   function Admit (Items : Register; Scope : History; Additional : Natural;
                   Definition : Basis; Budget : Limits) return Family is
      H : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      C : Accounting := (Scope => Scope, Definition => Definition, Scheduled => Items'Length,
                         Additional => Additional, others => <>);
      First : Natural := 0;
      procedure Bind (ID : Digest) is
      begin
         for Ch of ID loop
            if Ch not in '0' .. '9' | 'a' .. 'f' then
               raise Invalid_Source with "invalid trial digest";
            end if;
         end loop;
         Frame (H, ID);
      end Bind;
      procedure Check (S, Base : Source) is
      begin
         if S.Info.Count /= Base.Info.Count or S.Info.Periods /= Base.Info.Periods
           or S.Info.Stale /= Base.Info.Stale
           or S.Info.Funding /= Base.Info.Funding or S.Alignment /= Base.Alignment
           or (Definition = Active_Return and not S.Info.Paired)
           or S.Data (1).Strategy.Before /= Base.Data (1).Strategy.Before
         then
            raise Invalid_Source with "incompatible comparison";
         end if;
         for J in 1 .. S.Info.Count loop
            declare
               X : constant Observation := At_Ordinal (S, J);
               Y : constant Observation := At_Ordinal (Base, J);
            begin
               if X.Day /= Y.Day or else X.At_Time /= Y.At_Time or else
                 (Definition = Active_Return and then X.Benchmark /= Y.Benchmark)
               then
                  raise Invalid_Source with "incompatible clock or benchmark";
               end if;
            end;
         end loop;
      end Check;
   begin
      if Items'Length > Budget.Trials - Additional then
         raise Limit_Exceeded;
      elsif Items'First /= 1 or Items'Length = 0 or (Scope = Historical) /= (Additional > 0) then
         raise Invalid_Source with "research scope";
      end if;
      Frame (H, "market-trials-v1");
      Frame (H, Scope'Image);
      Frame (H, Additional'Image);
      Frame (H, Definition'Image);
      --  First pass validates the entire ledger and charges even undefined
      --  rows before any campaign-sized allocation.
      for I in Items'Range loop
         declare
            T : Trial renames Items (I);
         begin
            if Length (T.Strategy) = 0 or Length (T.Version) = 0 or Length (T.Purpose) = 0
              or (T.State = Recorded) = T.Data.Is_Empty or (T.State = Excluded and not T.Summary.Is_Empty)
              or T.Assumptions /= Items (1).Assumptions or T.Evaluation /= Items (1).Evaluation
            then
               raise Invalid_Source with "trial provenance or status";
            end if;
            Frame (H, I'Image);
            Frame (H, To_String (T.Strategy));
            Frame (H, To_String (T.Version));
            Frame (H, To_String (T.Purpose));
            Frame (H, T.State'Image);
            Bind (T.Parameters); Bind (T.Configuration); Bind (T.Experiment);
            Bind (T.Training); Bind (T.Evaluation); Bind (T.Assumptions);
            Frame (H, T.Summary.Is_Empty'Image);
            --  A caller may supply summary-only rows without a sweep digest
            --  that commits to their exact performance. Bind the ledger fields
            --  directly too, never the platform-dependent display ratios.
            if not T.Summary.Is_Empty then
               declare
                  R : constant Backtest.Portfolios.Report := T.Summary.Element;
               begin
                  Frame (H, R.Final.Cash'Image);
                  Frame (H, R.Final.Basis'Image);
                  Frame (H, R.Final.Realized'Image);
                  Frame (H, R.Final.Unrealized'Image);
                  Frame (H, R.Final.Market_Value'Image);
                  Frame (H, R.Final.Equity'Image);
                  Frame (H, R.Final.Commissions'Image);
                  Frame (H, R.Final.Slippage'Image);
                  Frame (H, R.Final.Buy_Notional'Image);
                  Frame (H, R.Final.Sell_Notional'Image);
                  Frame (H, R.Intentions'Image);
                  Frame (H, R.Buys'Image);
                  Frame (H, R.Sells'Image);
                  Frame (H, R.Total_Notional'Image);
                  Frame (H, R.Cash_Deferrals'Image);
                  Frame (H, R.Missing_Openings'Image);
                  Frame (H, R.Unresolved_Targets'Image);
                  Frame (H, R.Metrics.Net_Profit'Image);
                  Frame (H, R.Metrics.Undefined_Returns'Image);
                  Frame (H, R.Metrics.Stale_Valuations'Image);
                  --  These exact comparisons select the drawdown interval;
                  --  a summary-only caller need not have a covering trace.
                  Frame (H, R.Metrics.Maximum_Drawdown.Has_Loss'Image);
                  if R.Metrics.Maximum_Drawdown.Has_Loss then
                     Frame (H, R.Metrics.Maximum_Drawdown.Peak_At);
                     Frame (H, R.Metrics.Maximum_Drawdown.Trough_At);
                  end if;
                  if T.State = Recorded and then R.Final.Equity /=
                    T.Data.Constant_Reference.Element.Data.Last_Element.Strategy.After
                  then
                     raise Invalid_Source with "summary does not match final equity";
                  end if;
               end;
            end if;
            if T.State = Excluded then
               C.Skipped := C.Skipped + 1;
            else
               C.Executed := C.Executed + 1;
            end if;
            if T.State = Recorded then
               declare
                  S : Source renames T.Data.Constant_Reference.Element.all;
               begin
                  if S.Info.Count > Budget.Sessions or S.Info.Count > Budget.Cells - C.Cells then
                     raise Limit_Exceeded;
                  end if;
                  if First = 0 then
                     First := I;
                     C.Sessions := S.Info.Count;
                  end if;
                  Check (S, Items (First).Data.Constant_Reference.Element.all);
                  C.Cells := C.Cells + S.Info.Count;
                  Frame (H, S.Info.ID);
                  Frame (H, S.Alignment);
               end;
            end if;
         end;
      end loop;
      C.Declared := C.Executed + Additional;
      C.ID := GNAT.SHA256.Digest (H);
      H := GNAT.SHA256.Initial_Context;
      Frame (H, "market-aligned-v1");
      Frame (H, C.ID);
      return F : Family do
         F.Data.Reserve_Capacity (Ada.Containers.Count_Type (Items'Length));
         for I in Items'Range loop
            declare
               X : Cached := (Raw => Items (I), others => <>);
            begin
               if X.Raw.State = Recorded then
                  declare
                     S : Source renames X.Raw.Data.Constant_Reference.Element.all;
                     Path : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
                     A : constant Observation := At_Ordinal (S, 1);
                  begin
                     for J in 1 .. C.Sessions loop
                        declare
                           V : constant Observation := At_Ordinal (S, J);
                        begin
                           exit when not V.Strategy.Change.Available or else
                             (Definition = Active_Return and then not V.Benchmark.Change.Available);
                           Frame (Path, V.Strategy.After'Image);
                           if Definition = Absolute_Return then
                              X.Values.Append (V.Strategy.Change.Value);
                              X.Deviations.Append (Difference (V.Strategy, A.Strategy));
                           else
                              X.Values.Append (Difference (V.Strategy, V.Benchmark));
                              X.Deviations.Append (Active_Difference (V, A));
                           end if;
                        end;
                     end loop;
                     if X.Values.Last_Index = C.Sessions then
                        Frame (H, I'Image);
                        X.Path := GNAT.SHA256.Digest (Path);
                        F.Selected.Append (I);
                     else
                        X.Values.Clear;
                        X.Deviations.Clear;
                     end if;
                  end;
               end if;
               F.Data.Append (X);
            end;
         end loop;
         C.Matrix_ID := GNAT.SHA256.Digest (H);
         C.Aligned := F.Selected.Last_Index;
         C.Missing := C.Executed - C.Aligned;
         F.Info := C;
      end return;
   end Admit;
end Market.Validation.Statistics.Trials;
