--  SPDX-License-Identifier: Apache-2.0

with Market.Collection;
with Research_Config.Minute;

package Research_Report.Minute is
   --  Summary and content identity of a completed minute run.
   --
   --  The run identity is the SHA-256 of `N:value` framed ASCII fields:
   --  `market-research-minute-run-v1`, the replay digest, the financial trace
   --  digest, the execution model, capital, target ceiling, fixed and
   --  proportional commission, slippage, the performance model, sessions per
   --  year, the strategy, its implementation version and its canonical
   --  parameters. The replay digest covers labels, lag, cutoff, missing
   --  policy, calendar, series and bars. Paths, timings and approximate
   --  metrics are excluded. Internal to the research terminal; no state is
   --  kept between calls.

   --  Execution model name of the report.
   Execution_Model : constant String := "cash-constrained-next-eligible-minute-open";
   --  Name of the return and annualization conventions of the report.
   Performance_Model : constant String := "release-and-session-returns-zero-risk-free-act365-v1";

   --  Hashes the canonical `market-portfolio-minute-v1` trace as it is
   --  streamed, without retaining its bytes.
   --  @param Item Completed ledger.
   --  @return SHA-256 of the bytes of its `Write_Trace`.
   function Trace_Digest (Item : Research_Config.Minute.MP.Result) return Digest;

   --  Computes the run identity described above.
   --  @param Item Completed ledger.
   --  @param Settings Settings that Item was run with.
   --  @param Trace_Hash `Trace_Digest (Item)`.
   --  @return Lowercase hexadecimal SHA-256.
   function Identity
     (Item : Research_Config.Minute.MP.Result; Settings : Research_Config.Minute.Configuration;
      Trace_Hash : Digest) return Digest;

   --  Encodes the report object with the sections `run`, `portfolio`,
   --  `performance`, `execution` and `positions`. Exact values are
   --  eight-place strings, ratios scientific-notation strings and
   --  unavailable values `null`.
   --  @param Item Completed ledger.
   --  @param Totals Performance summary of Item.
   --  @param Settings Settings that Item was run with.
   --  @param Trace_Hash `Trace_Digest (Item)`.
   --  @param Run_Hash `Identity` of the run.
   --  @return JSON text of at most 64,512 bytes.
   --  @exception Program_Error The report does not fit.
   function Summary
     (Item : Research_Config.Minute.MP.Result; Totals : Research_Config.Minute.MF.Summary;
      Settings : Research_Config.Minute.Configuration; Trace_Hash, Run_Hash : Digest) return String;

   --  Encodes the comparison object of a run with a benchmark: `policy`,
   --  `assumptions`, `identity`, `execution`, `account`, `costs`,
   --  `performance` of the benchmark and `relative`. `costs` splits the
   --  excess profit at the executed quantities: direct costs are commissions
   --  plus modeled slippage, both already contained in equity. Same number
   --  formats as `Summary`.
   --  @param Item Completed comparison.
   --  @param Ledger Strategy ledger that Item compares.
   --  @return JSON text of at most 64,512 bytes.
   --  @exception Program_Error The object does not fit, or the policy names
   --  a series that Ledger does not hold.
   function Comparison
     (Item : Research_Config.Minute.MB.Result; Ledger : Research_Config.Minute.MP.Result) return String;

   --  Whole seconds between two canonical UTC timestamps. Counts calendar
   --  days, so that no range of supported years overflows a Duration.
   --  @param First Earlier time.
   --  @param Last Later time.
   --  @return Elapsed seconds, negative if Last precedes First.
   function Seconds_Between (First, Last : Market.Collection.Timestamp) return Long_Long_Integer;

   --  Image of an approximate ratio in scientific notation.
   --  @param Value Ratio to print.
   --  @return Its image without blanks.
   function Image (Value : Research_Config.Minute.MF.Ratio) return String;
end Research_Report.Minute;
