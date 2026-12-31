--  SPDX-License-Identifier: Apache-2.0

private with Ada.Containers;

generic
   --  Number of slots.
   Size : Positive;
   --  Type of a slot.
   type Value is private;
package Repro.Hidden is
   --  Helper of the fixture.
   --  @formal Size Number of slots.
   --  @formal Value Type of a slot.

   --  A slot number.
   subtype Slot is Positive range 1 .. Size;

   --  Return the argument.
   --  @param Item Any value.
   --  @return Item.
   function Same (Item : Value) return Value;
private
   Largest : constant Ada.Containers.Count_Type := 8;
end Repro.Hidden;
