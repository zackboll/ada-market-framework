--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;
with GNAT.SHA256;

package body Market.Validation.Statistics.Overfitting is
   use type Real;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Real);

   function Compare (Item : Trials.Family; Threshold : Real; Retain : Boolean;
                     Budget : Pair_Budget) return Dependence is
      C : constant Trials.Accounting := Trials.Counts (Item);
      N : constant Work := Work (C.Aligned);
      P : constant Work := N * (N - 1) / 2;
      H : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      Sum : Real := 0.0;
   begin
      if Threshold not in -1.0 .. 1.0 then
         raise Invalid_Source;
      elsif P > Budget.Pairs or P > Work (Natural'Last) or (Retain and P > Budget.Cells)
        or (C.Sessions > 0 and then P > Budget.Observations / Work (C.Sessions))
      then
         raise Limit_Exceeded;
      end if;
      Frame (H, "market-dependence-v1");
      Frame (H, C.Matrix_ID);
      Frame (H, Trials.Canonical (Threshold));
      Frame (H, Retain'Image);
      return R : Dependence do
         R.ID := GNAT.SHA256.Digest (H);
         R.Family := C;
         R.Total := Natural (P);
         R.Threshold := Threshold;
         if Retain then
            R.Matrix.Reserve_Capacity (Ada.Containers.Count_Type (P));
         end if;
         for I in 1 .. C.Aligned loop
            for J in I + 1 .. C.Aligned loop
               declare
                  A : Pair := (Trials.Original (Item, I), Trials.Original (Item, J), C.Sessions,
                               Identical => Trials.Path_ID (Item, I) = Trials.Path_ID (Item, J), others => <>);
                  MX, MY, XX, YY, XY, DX, DY, W, V : Real := 0.0;
               begin
                  --  Bivariate Welford update; fixed origins cancel from covariance.
                  for K in 1 .. C.Sessions loop
                     DX := Trials.Value (Item, A.Left, K, True) - MX;
                     DY := Trials.Value (Item, A.Right, K, True) - MY;
                     W := Real (K - 1) / Real (K);
                     XX := XX + W * DX * DX;
                     YY := YY + W * DY * DY;
                     XY := XY + W * DX * DY;
                     MX := MX + DX / Real (K);
                     MY := MY + DY / Real (K);
                  end loop;
                  if A.Identical then
                     R.Identical := R.Identical + 1;
                  end if;
                  if C.Sessions > 1 then
                     A.Covariance := (True, XY / Real (C.Sessions - 1));
                  end if;
                  if XX > 0.0 and YY > 0.0 then
                     V := XY / Math.Sqrt (XX * YY);
                     --  Cauchy-Schwarz bounds roundoff at the endpoints.
                     V := Real'Min (1.0, Real'Max (-1.0, V));
                     A.Correlation := (True, V);
                     Sum := Sum + V;
                     if not R.Minimum.Available or else V < R.Minimum.Value then
                        R.Minimum := A.Correlation;
                     end if;
                     if not R.Maximum.Available or else V > R.Maximum.Value then
                        R.Maximum := A.Correlation;
                     end if;
                     if V > Threshold then
                        R.Above := R.Above + 1;
                     end if;
                  else
                     R.Undefined := R.Undefined + 1;
                  end if;
                  if Retain then
                     R.Matrix.Append (A);
                  end if;
               end;
            end loop;
         end loop;
         if R.Total > R.Undefined then
            R.Mean := (True, Sum / Real (R.Total - R.Undefined));
         end if;
      end return;
   end Compare;
end Market.Validation.Statistics.Overfitting;
