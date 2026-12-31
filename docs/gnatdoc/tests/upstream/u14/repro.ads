--  SPDX-License-Identifier: Apache-2.0

package Repro is
   --  Operators and functions with the same profiles.

   --  Two numbers.
   type Pair is private;

   --  Compare two pairs.
   --  @param Left First operand.
   --  @param Right Second operand.
   --  @return The result.
   function "=" (Left, Right : Pair) return Boolean;

   --  Named control with the profile of "=".
   --  @param Left First operand.
   --  @param Right Second operand.
   --  @return The result.
   function Same (Left, Right : Pair) return Boolean;

   --  Add two pairs.
   --  @param Left First operand.
   --  @param Right Second operand.
   --  @return The result.
   function "+" (Left, Right : Pair) return Pair;

   --  Subtract two pairs.
   --  @param Left First operand.
   --  @param Right Second operand.
   --  @return The result.
   function "-" (Left, Right : Pair) return Pair;

   --  Negate a pair; overloads the binary operator.
   --  @param Item The operand.
   --  @return The result.
   function "-" (Item : Pair) return Pair;

   --  Absolute value; the operator symbol is a word.
   --  @param Item The operand.
   --  @return The result.
   function "abs" (Item : Pair) return Pair;

   --  Named control with a unary profile.
   --  @param Item The operand.
   --  @return The result.
   function Negated (Item : Pair) return Pair;
private
   type Pair is record
      A, B : Integer := 0;
   end record;
end Repro;
