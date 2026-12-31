--  SPDX-License-Identifier: Apache-2.0

with Repro.Hidden;

package body Repro is

   function Kept (Item : Count) return Count is
   begin
      return Repro.Hidden.Same (Item);
   end Kept;
end Repro;
