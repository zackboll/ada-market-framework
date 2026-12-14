--  SPDX-License-Identifier: Apache-2.0

package body Market.Validation.Statistics.Random is
   use type Word;
   function Initialize (Seed : Word) return Generator is ((Counter => Seed));

   function Next_Word (State : in out Generator) return Word is
      function Shift (Value : Word; Count : Natural) return Word renames Interfaces.Shift_Right;
      Z : Word;
   begin
      State.Counter := State.Counter + 16#9E3779B97F4A7C15#;
      Z := State.Counter;
      Z := (Z xor Shift (Z, 30)) * 16#BF58476D1CE4E5B9#;
      Z := (Z xor Shift (Z, 27)) * 16#94D049BB133111EB#;
      return Z xor Shift (Z, 31);
   end Next_Word;

   function Below (State : in out Generator; Bound : Word) return Word is
      --  Modular negation gives 2**64 - Bound without a wider integer.
      Threshold : constant Word := (-Bound) mod Bound;
      Value : Word;
   begin
      loop
         Value := Next_Word (State);
         exit when Value >= Threshold;
      end loop;
      return Value mod Bound;
   end Below;
end Market.Validation.Statistics.Random;