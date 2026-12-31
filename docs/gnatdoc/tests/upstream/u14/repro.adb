--  SPDX-License-Identifier: Apache-2.0

package body Repro is
   function "=" (Left, Right : Pair) return Boolean is
   begin
      return Left.A = Right.A and then Left.B = Right.B;
   end "=";

   function Same (Left, Right : Pair) return Boolean is
   begin
      return Left = Right;
   end Same;

   function "+" (Left, Right : Pair) return Pair is
   begin
      return (Left.A + Right.A, Left.B + Right.B);
   end "+";

   function "-" (Left, Right : Pair) return Pair is
   begin
      return (Left.A - Right.A, Left.B - Right.B);
   end "-";

   function "-" (Item : Pair) return Pair is
   begin
      return (-Item.A, -Item.B);
   end "-";

   function "abs" (Item : Pair) return Pair is
   begin
      return (abs Item.A, abs Item.B);
   end "abs";

   function Negated (Item : Pair) return Pair is
   begin
      return -Item;
   end Negated;
end Repro;
