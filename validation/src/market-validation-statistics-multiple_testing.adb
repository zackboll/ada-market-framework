--  SPDX-License-Identifier: Apache-2.0

with GNAT.SHA256;
with Ada.Containers.Ordered_Sets;
with Market.Validation.Statistics.Trials;

package body Market.Validation.Statistics.Multiple_Testing is
   subtype Real is Performance.Ratio;
   use type Real;
   package IDs is new Ada.Containers.Ordered_Sets (Positive);
   type Position is record
      P : Real;
      Index : Positive;
   end record;
   function Before (L, R : Position) return Boolean is
     (L.P < R.P or else (L.P = R.P and then L.Index < R.Index));
   package Positions is new Ada.Containers.Vectors (Positive, Position);
   package Sorting is new Positions.Generic_Sorting (Before);

   function Adjust (Items : Tests; Declared : Positive; Rule : Method;
                    Alpha : Real; Maximum : Natural) return Report is
      H : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      Seen : IDs.Set;
      Order : Positions.Vector;
      Scale : Real := 1.0;
      Running : Real := (if Rule = Holm then 0.0 else 1.0);
   begin
      if Declared > Maximum or else Declared = Positive'Last then
         raise Limit_Exceeded;
      elsif Items'Length > Declared or else not (Alpha > 0.0 and Alpha < 1.0) then
         raise Invalid_Source;
      end if;
      Frame (H, "market-adjust-v1");
      Frame (H, Rule'Image);
      Frame (H, Declared'Image);
      Frame (H, Trials.Canonical (Alpha));
      return R : Report do
         R.Rule := Rule;
         R.Alpha := Alpha;
         R.Declared := Declared;
         R.Additional := Declared - Items'Length;
         for Test of Items loop
            if Seen.Contains (Test.ID) then
               raise Invalid_Source with "duplicate hypothesis";
            end if;
            Seen.Insert (Test.ID);
            Frame (H, Test.ID'Image);
            Frame (H, Test.Kind'Image);
            R.Rows.Append (Decision'(Test, (Available => False), False));
            if Test.Raw.Available then
               if Test.Raw.Value not in 0.0 .. 1.0 then
                  raise Invalid_Source;
               end if;
               Frame (H, Trials.Canonical (Test.Raw.Value));
               Order.Append (Position'(Test.Raw.Value, R.Rows.Last_Index));
            else
               Frame (H, "absent");
            end if;
         end loop;
         R.ID := GNAT.SHA256.Digest (H);
         R.Available := Order.Last_Index;
         R.Missing := Items'Length - R.Available;
         Sorting.Sort (Order);
         --  Conceptual missing unit p-values sort last. Their suffix minimum
         --  is one after capping, so no dummy storage is necessary.
         if Rule = BY_Method then
            for I in 2 .. Declared loop
               Scale := Scale + 1.0 / Real (I);
            end loop;
         end if;
         for K in 1 .. R.Available loop
            declare
               I : constant Positive := (if Rule in BH | BY_Method then R.Available + 1 - K else K);
               X : constant Position := Order.Element (I);
               M : constant Real := Real (Declared);
               A : Real;
            begin
               case Rule is
                  when Bonferroni => Running := M * X.P;
                  when Holm => Running := Real'Max (Running, Real (Declared - I + 1) * X.P);
                  when BH | BY_Method => Running := Real'Min (Running, Scale * M * X.P / Real (I));
               end case;
               A := Real'Min (1.0, Running);
               R.Rows (X.Index).Adjusted := (True, A);
               R.Rows (X.Index).Reject := A <= Alpha;
            end;
         end loop;
      end return;
   end Adjust;
end Market.Validation.Statistics.Multiple_Testing;
