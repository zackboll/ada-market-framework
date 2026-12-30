--  SPDX-License-Identifier: Apache-2.0

package Market.Validation.Statistics.Distributions is
   --  Empirical statistics for finite available values only. Quantile ranks
   --  use linear interpolation at zero-based h = (n - 1) * p (type 7).

   --  Exact proportion on a 1/20,000 grid, including both endpoints. This also
   --  represents the half-basis-point tails of odd confidence basis points.
   subtype Rank is Natural range 0 .. 20_000;

   --  Finite approximate values, without absent observations or placeholders.
   type Values is array (Positive range <>) of Performance.Ratio;

   --  Summary of the available subset, respecting the requested coverage.
   type Summary is record
      --  Number of attempted evaluations.
      Requested : Natural;
      --  Number of finite values supplied.
      Available : Natural;
      --  Requested minus Available.
      Unavailable : Natural;
      --  True if no values are available or the required count is not reached.
      Insufficient : Boolean;
      --  Smallest available value, absent with insufficient coverage.
      Minimum : Performance.Metric;
      --  Largest available value, absent with insufficient coverage.
      Maximum : Performance.Metric;
      --  Arithmetic mean, absent with insufficient coverage.
      Mean : Performance.Metric;
      --  Empirical 50th percentile, absent with insufficient coverage.
      Median : Performance.Metric;
      --  Sample standard deviation, absent with insufficient coverage, below two
      --  values or if unrepresentable.
      Sample_Deviation : Performance.Metric;
   end record;

   --  Empirical quantile of sorted available values. Empty inputs return
   --  unavailable; singleton inputs return their sole value at every rank.
   --  Endpoint ranks give the minimum and maximum. Ties are not removed.
   --  @param Sorted Finite values in nondecreasing order (caller precondition).
   --  @param P Exact rank on the 1/20,000 grid.
   --  @return Interpolated finite value, or unavailable if empty.
   function Quantile (Sorted : Values; P : Rank) return Performance.Metric;

   --  Summarize a sorted finite sample without modifying it, in linear time.
   --  @param Sorted Available finite values in nondecreasing order (caller precondition).
   --  @param Requested Total attempts, including unavailable ones.
   --  @param Minimum_Count Minimum available count demanded by the caller.
   --  @return Independent availability counts and empirical summary.
   --  @exception Constraint_Error Sorted contains more elements than Requested.
   function Summarize (Sorted : Values; Requested, Minimum_Count : Natural) return Summary;
end Market.Validation.Statistics.Distributions;