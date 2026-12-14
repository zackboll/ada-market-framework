--  SPDX-License-Identifier: Apache-2.0

with Interfaces;

package Market.Validation.Statistics.Random is
   --  Local SplitMix64 streams for reproducible simulation, not cryptography.
   --  No entropy, clocks or shared state are used. Serialize accesses to a
   --  stream; independent objects may be used concurrently.

   --  Version of the seed, word generation and bounded selection contract.
   Version : constant String := "splitmix64-reject-low-v1";

   --  Exact modular 64-bit seed or generated word.
   subtype Word is Interfaces.Unsigned_64;

   --  Copyable sequence state; default equivalent to Initialize (0).
   type Generator is private;

   --  Construct a local stream with state equal to Seed, without warm-up.
   --  @param Seed Exact 64-bit initial counter.
   --  @return Stream positioned before the first draw.
   function Initialize (Seed : Word) return Generator;

   --  Add 0x9E3779B97F4A7C15 to state and set z to that state. Replace z by
   --  (z xor (z >> 30)) times 0xBF58476D1CE4E5B9, then by (z xor (z >> 27))
   --  times 0x94D049BB133111EB; return z xor (z >> 31). All arithmetic is
   --  modulo 2**64 and all right shifts zero-fill.
   --  @param State Stream advanced by exactly one word.
   --  @return Mixed unsigned word.
   function Next_Word (State : in out Generator) return Word;

   --  Reject words less than 2**64 mod Bound, then return word mod Bound.
   --  The accepted range contains equally many representatives of each index.
   --  @param State Stream advanced by at least one word, even for Bound = 1.
   --  @param Bound Nonzero exclusive upper bound.
   --  @return Index in 0 .. Bound - 1, without modulo bias.
   --  @exception Constraint_Error Bound is zero; State is unchanged.
   function Below (State : in out Generator; Bound : Word) return Word;

private
   --  Counter prior to its next Weyl increment, also the complete copy state.
   type Generator is record
      --  Current modular counter, not the last mixed output.
      Counter : Word := 0;
   end record;
end Market.Validation.Statistics.Random;