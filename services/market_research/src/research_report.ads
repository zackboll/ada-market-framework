--  SPDX-License-Identifier: Apache-2.0

with Research_Config;
with Market.Strategies;
private with GNAT.SHA256;

package Research_Report is
   --  Bounded summaries or canonical trace on standard output.
   --
   --  Encodes a completed `Market.Backtest.Portfolios` result as the
   --  version 1 research report (sections `run`, `portfolio`,
   --  `performance`, `execution` and `positions`, in that fixed order, with
   --  positions in the result's canonical slot order), streams its
   --  canonical financial trace, and computes the report's content hashes.
   --  Hashes are lowercase hexadecimal SHA-256: the trace hash over the
   --  trace bytes, the opening-schedule and run hashes over `N:value`
   --  framed ASCII fields. The run identity commits to the replay, the
   --  opening schedule, the financial trace, the annualization convention,
   --  the strategy, its implementation version and its canonical
   --  parameters; it excludes paths, timing and the host. Approximate
   --  ratios are reported but never hashed.
   --
   --  Exact values (money, prices and shares) are eight-place decimal
   --  strings. Ratios are approximate fractions, not percentages: JSON
   --  numbers in the command's report, scientific-notation strings in
   --  `Web_Summary`, and `null` (or `unavailable` in readable output) when a
   --  metric is undefined or not finite.
   --
   --  An internal engineering interface of `market-backtest` and the
   --  research terminal, not a supported library API. Subprograms keep no
   --  state between calls; `Write` uses the current output file.

   --  Output selected by `market-backtest`'s options.
   type Format is (
      --  Indented `name: value` lines in named sections.
      Readable,
      --  One JSON object on one line (`--json`).
      JSON,
      --  The canonical financial trace followed by a newline (`--trace`).
      Trace);

   --  Lowercase hexadecimal SHA-256.
   subtype Digest is String (1 .. 64);

   --  Canonical report parameter names and strings, in hash order.
   --  Calls `Emit` once per parameter: none for `Cash`; `target_shares` for
   --  `Buy_Hold`; `fast_period`, `slow_period` and `target_shares` for
   --  `Dual_SMA`; `period`, `entry_threshold`, `exit_threshold` and
   --  `target_shares` for `RSI`. Periods are unsigned decimal integers,
   --  shares are exact eight-place decimals, and RSI thresholds are the
   --  eight-place decimals they were configured with (the approximate
   --  threshold is rounded back to that grid).
   --  @param Choice Strategy and validated parameters.
   --  @param Emit Synchronous callback receiving each `Name` and `Value`;
   --  an exception it raises propagates and ends the enumeration.
   procedure Parameters
     (Choice : Research_Config.Rule; Emit : not null access procedure (Name, Value : String));

   --  Exact eight-decimal share image.
   --  @param Value Nonnegative share quantity.
   --  @return Unsigned decimal with exactly eight fractional digits, for
   --  example `1.25000000`.
   function Shares (Value : Market.Strategies.Target_Quantity) return String;

   --  Hash the canonical financial trace without retaining its bytes.
   --  @param Item Completed run result.
   --  @return SHA-256 of the bytes `Market.Backtest.Portfolios.Write_Trace`
   --  produces for `Item`, which `Write` with `Trace` prints.
   function Trace_Digest (Item : Research_Config.P.Result) return Digest;

   --  Same financial report and hash framing as CLI v1, with web-safe ratio
   --  strings and final mark provenance. Encode once before publishing a run.
   --  Positions also carry their final closing `mark` (or `null`).
   --  @param Item Completed run result.
   --  @param Settings The settings `Item` was run with.
   --  @param Trace_Hash `Trace_Digest (Item)`, computed by the caller once
   --  per run; another value produces a wrong `run_sha256`.
   --  @param Identity Set to the run identity (`run_sha256`).
   --  @return The JSON report object, at most 65,536 bytes.
   --  @exception Program_Error The report does not fit in 65,536 bytes.
   function Web_Summary
     (Item : Research_Config.P.Result; Settings : Research_Config.Configuration;
      Trace_Hash : Digest; Identity : out Digest) return String;

   --  Prints the report of a completed run to the current output file:
   --  readable lines, one JSON line, or the canonical trace and a newline
   --  that is not part of the trace or its hash. The report hashes the trace
   --  of this result; the run is not repeated. Readable lines are printed as
   --  they are encoded, and the trace is streamed, so a failure can leave a
   --  prefix with the recipient.
   --  @param Item Completed run result.
   --  @param Settings The settings `Item` was run with.
   --  @param Mode Output to produce.
   --  @exception Program_Error The JSON report does not fit in 65,536 bytes.
   procedure Write
     (Item : Research_Config.P.Result; Settings : Research_Config.Configuration; Mode : Format);
private
   --  Removes the surrounding blanks of a numeric image.
   --  @param Text Text to trim.
   --  @return Text without leading and trailing blanks.
   function Trim (Text : String) return String;

   --  Adds one `N:value` framed field to a content hash.
   --  @param Ctx Hash to extend.
   --  @param Text ASCII field value.
   procedure Frame (Ctx : in out GNAT.SHA256.Context; Text : String);
end Research_Report;
