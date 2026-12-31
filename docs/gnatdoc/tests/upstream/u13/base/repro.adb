--  SPDX-License-Identifier: Apache-2.0

with Repro.Hidden;

package body Repro is
   package Slots is new Repro.Hidden (Size => 1, Value => Count);

   function Kept (Item : Count) return Count is
   begin
      return Slots.Same (Item);
   end Kept;
end Repro;
