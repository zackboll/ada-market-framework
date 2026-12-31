--  SPDX-License-Identifier: Apache-2.0

private
--  The keywords may be apart.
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
end Repro.Hidden;
