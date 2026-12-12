--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;

package body Market.Indicators.Rolling is
   procedure Free is new Ada.Unchecked_Deallocation (Buffer, Buffer_Access);

   overriding procedure Finalize (Self : in out Window) is
   begin
      Free (Self.Data);
   end Finalize;

   procedure Configure (Self : in out Window; Period : Period_Type) is
      Data : constant Buffer_Access := new Buffer (1 .. Period);
   begin
      Free (Self.Data);
      Self.Data := Data;
      Clear (Self);
   end Configure;

   procedure Clear (Self : in out Window) is
   begin
      Self.Count := 0;
      Self.Slot := 1;
      Self.Sum := 0;
   end Clear;

   function Capacity (Self : Window) return Period_Type is (Self.Data'Last);

   function Count_After_Push (Self : Window) return Period_Type is
     (Integer'Min (Self.Count + 1, Capacity (Self)));

   function Sum_After_Push (Self : Window; X : Price_Units) return Window_Sum is
     (Self.Sum - (if Self.Count = Capacity (Self)
                  then Window_Sum (Self.Data (Self.Slot)) else 0)
      + Window_Sum (X));

   function Squared_Offsets_After_Push
     (Self : Window; X, Center : Price_Units; Fraction : Value) return Value
   is
      Sum : Value := 0.0;
   begin
      --  This is called only when the candidate window is full. Read the
      --  candidate in place of the outgoing slot without modifying the ring.
      for I in Self.Data'Range loop
         declare
            Close : constant Price_Units := (if I = Self.Slot then X else Self.Data (I));
            Offset : constant Value := Value (Close - Center) - Fraction;
         begin
            Sum := Sum + Offset * Offset;
         end;
      end loop;
      return Sum;
   end Squared_Offsets_After_Push;

   procedure Push (Self : in out Window; X : Price_Units; Sum : Window_Sum) is
   begin
      Self.Data (Self.Slot) := X;
      Self.Sum := Sum;
      Self.Count := Count_After_Push (Self);
      Self.Slot := (if Self.Slot = Capacity (Self) then 1 else Self.Slot + 1);
   end Push;
end Market.Indicators.Rolling;