--  SPDX-License-Identifier: Apache-2.0

package Repro is
   --  Public root package of the fixture.

   --  A small count.
   type Count is range 0 .. 99;

   --  Return the argument.
   --  @param Item Any count.
   --  @return Item.
   function Kept (Item : Count) return Count;
end Repro;
