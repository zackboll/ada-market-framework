--  SPDX-License-Identifier: Apache-2.0

private generic
   --  Number of directed objectives compared for one pair of candidates.
   Width : Positive;
   --  Compare two candidates on one objective after applying its direction.
   --  Must be a strict weak preference: antisymmetric, and transitive in each
   --  objective. Called only with positions supplied in a list.
   --  @param Left Raw ordinal of the first candidate.
   --  @param Right Raw ordinal of the second candidate.
   --  @param Objective One-based objective position, 1 .. Width.
   --  @return Negative if Left is preferred, zero if equal, positive if Right is.
   with function Prefer (Left, Right, Objective : Positive) return Integer;
package Market.Optimization.Selection_Order is
   --  Ranking and first-frontier algorithms over raw ordinals, independent of
   --  any metric type. No objective values are stored here; the caller owns
   --  them. Each call uses only its own stack workspace and is reentrant.
   --  @formal Width Number of objectives compared for each pair.
   --  @formal Prefer Directed comparison of two ordinals on one objective.

   --  Raw candidate ordinals.
   type Position_List is array (Positive range <>) of Positive;

   --  One flag per position of a list.
   type Flags is array (Positive range <>) of Boolean;

   --  Stable lexicographic merge sort in O(N log N) comparisons. Complete ties
   --  are ordered by increasing ordinal, independently of the input order.
   --  @param List Distinct ordinals; reordered in place.
   procedure Sort (List : in out Position_List);

   --  Mark the first nondominated frontier in O(N^2 * Width) comparisons and
   --  O(N) auxiliary storage, without a dominance matrix. Equal tuples never
   --  dominate one another.
   --  @param List Distinct ordinals, in any order.
   --  @param Kept True for each position of List not dominated by another.
   --  @exception Constraint_Error Kept and List differ in length.
   procedure Front (List : Position_List; Kept : out Flags);
end Market.Optimization.Selection_Order;
