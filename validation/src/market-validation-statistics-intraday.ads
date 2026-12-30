--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;

package Market.Validation.Statistics.Intraday is
   --  Capture completed minute evidence as one observation per represented
   --  trading day (Timing.Day, never the UTC date): the final evaluated
   --  valuation of that day. Funding is the first evaluation's opening label
   --  and is not an observation. Each session starts from the previous
   --  session's ending equity. Warm-up is excluded. Nothing is executed,
   --  replayed or read from storage, and the returned source owns its rows.
   --  A ledger's releases are scanned twice, first only to count sessions,
   --  and a comparison's once; retained storage grows with sessions.

   --  Capture a completed minute ledger.
   --  @param Item Completed portfolio of any strategy mode, borrowed for the call.
   --  @param Sessions_Per_Year Original explicit annualization assumption.
   --  @param Policy Applies to held instruments with a carried close at a
   --  session endpoint. Stale flat and interior marks are only reported.
   --  @param Max_Source Maximum number of sessions, checked before allocation.
   --  @param Origin Optional enclosing validation identity, lowercase hexadecimal.
   --  @return Owned source whose parent is the SHA-256 of the ledger trace.
   --  @exception Invalid_Source No evaluations or invalid Origin.
   --  @exception Stale_Source Policy rejects a session endpoint.
   --  @exception Limit_Exceeded Session count exceeds Max_Source or
   --  Market.Replay.Max_Sessions (4,096).
   function Capture
     (Item : Backtest.Intraday.Portfolios.Result;
      Sessions_Per_Year : Backtest.Intraday.Performance.Frequency;
      Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source;

   --  Capture both sides of a completed passive comparison, one shared row
   --  per session. Annualization is the comparison's own assumption.
   --  @param Item Completed comparison, borrowed for the call.
   --  @param Policy As for a ledger, applied to either side's endpoint.
   --  @param Max_Source Maximum number of sessions, checked before allocation.
   --  @param Origin Optional enclosing comparison identity, lowercase hexadecimal.
   --  @return Owned paired source whose parent is the comparison identity.
   --  @exception Invalid_Source Session groups disagree or do not cover every
   --  evaluation, or invalid Origin.
   --  @exception Stale_Source Policy rejects a session endpoint.
   --  @exception Limit_Exceeded Session count exceeds Max_Source or
   --  Market.Replay.Max_Sessions (4,096).
   function Capture
     (Item : Backtest.Intraday.Benchmarks.Result;
      Policy : Stale_Policy; Max_Source : Natural; Origin : Digest := No_Origin) return Source;
end Market.Validation.Statistics.Intraday;
