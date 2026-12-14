--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;

package body Market.Validation.Statistics.Distributions is
   subtype Ratio is Performance.Ratio;
   use type Ratio;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Ratio);

   function Quantile (Sorted : Values; P : Rank) return Performance.Metric is
   begin
      if Sorted'Length = 0 then
         return (Available => False);
      end if;
      declare
         H : constant Long_Long_Integer := Long_Long_Integer (Sorted'Length - 1) * Long_Long_Integer (P);
         I : constant Positive := Sorted'First + Natural (H / Long_Long_Integer (Rank'Last));
         Remainder : constant Natural := Natural (H mod Long_Long_Integer (Rank'Last));
      begin
         if Remainder = 0 then
            return (True, Sorted (I));
         end if;
         declare
            L : constant Ratio := Sorted (I);
            R : constant Ratio := Sorted (I + 1);
            W : constant Ratio := Ratio (Remainder) / Ratio (Rank'Last);
         begin
            --  Same-sign differences are bounded; opposite-sign weighted
            --  sums do not need to form a potentially overflowing range.
            return (True, (if L < 0.0 and then R > 0.0 then (1.0 - W) * L + W * R else L + W * (R - L)));
         end;
      end;
   end Quantile;

   function Summarize (Sorted : Values; Requested, Minimum_Count : Natural) return Summary is
      N : constant Natural := Sorted'Length;
      Result : Summary := (Requested, N, Requested - N, N = 0 or else N < Minimum_Count, others => <>);
   begin
      if not Result.Insufficient then
         Result.Minimum := (True, Sorted (Sorted'First));
         Result.Maximum := (True, Sorted (Sorted'Last));
         Result.Median := Quantile (Sorted, 10_000);
         declare
            Scale : constant Ratio := Ratio'Max (abs Result.Minimum.Value, abs Result.Maximum.Value);
            Mean, SS : Ratio := 0.0;
            I : Natural := 0;
         begin
            if Scale > 0.0 then
               --  Scale before squaring so representable dispersions are not
               --  lost just because their squares would overflow.
               for Value of Sorted loop
                  I := I + 1;
                  declare
                     D : constant Ratio := Value / Scale - Mean;
                  begin
                     Mean := Mean + D / Ratio (I);
                     SS := SS + (Ratio (I - 1) / Ratio (I)) * D * D;
                  end;
               end loop;
            end if;
            Result.Mean := (True, Mean * Scale);
            if N >= 2 then
               declare
                  Sigma : constant Ratio := Math.Sqrt (SS / Ratio (N - 1));
               begin
                  if Sigma <= 1.0 or else Scale <= Ratio'Last / Sigma then
                     Result.Sample_Deviation := (True, Sigma * Scale);
                  end if;
               end;
            end if;
         end;
      end if;
      return Result;
   end Summarize;
end Market.Validation.Statistics.Distributions;