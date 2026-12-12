--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Indicator_Fixtures;

procedure Indicator_Probe is
   use Ada.Command_Line, Ada.Text_IO, Indicator_Fixtures;
   package Float_IO is new Ada.Text_IO.Float_IO (I.Value);
   Self : Suite;

   function Field (X : I.Value) return String is
      Image : String (1 .. 40);
   begin
      Float_IO.Put (Image, X, Aft => 23, Exp => 5);
      return Ada.Strings.Fixed.Trim (Image, Ada.Strings.Both);
   end Field;

   function Field (X : I.Sample) return String is
     (if X.Ready then X.At_Time & ":" & Field (X.Amount) else "-");

   function N (Index : Positive) return I.Period_Type is
     (Integer'Value (Argument (Index)));
begin
   Initialize (Self, (N (1), N (2), N (3), N (4), N (5), N (6), N (7), N (8)),
               I.Value'Value (Argument (9)));
   Put_Line (I.Value'Machine_Mantissa'Image);
   while not End_Of_File loop
      Update (Self, B.Parse_CSV_Row (Get_Line));
      declare
         X : constant Snapshot := Current (Self);
         function Bands_Field (V : I.Value) return String is (X.W.At_Time & ":" & Field (V));
      begin
         Put (Field (X.S) & "," & Field (X.E) & "," & Field (X.R) & ","
              & Field (X.M.Line) & "," & Field (X.M.Signal) & "," & Field (X.M.Histogram) & ",");
         if X.W.Ready then
            Put (Bands_Field (X.W.Middle) & "," & Bands_Field (X.W.Upper) & ","
                 & Bands_Field (X.W.Lower) & "," & Bands_Field (X.W.Standard_Deviation) & ",");
         else
            Put ("-,-,-,-,");
         end if;
         Put_Line (Field (X.A));
      end;
   end loop;
end Indicator_Probe;