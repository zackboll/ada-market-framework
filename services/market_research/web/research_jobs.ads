--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;

package Research_Jobs is
   --  Lifecycle vocabulary of one research run, shared by the daily and the
   --  minute mode. `Research_Jobs.Slots` holds the handoff itself. Internal
   --  to the research terminal composition; not a supported library
   --  interface.

   --  Phases of a run, in order.
   --  @enum Capturing Checking the schedule and reading the input.
   --  @enum Simulating Simulating the portfolio.
   --  @enum Hashing Hashing the trace.
   --  @enum Projecting Building the browser view and summary.
   type Phase is (Capturing, Simulating, Hashing, Projecting);

   --  State of the current run.
   --  @enum Idle No run, or the last one was acknowledged.
   --  @enum Accepted Admitted; awaiting the research task.
   --  @enum Capturing The replay input is read from SQLite.
   --  @enum Simulating The simulation runs.
   --  @enum Finalizing The trace is hashed and the view projected.
   --  @enum Completed A result is published.
   --  @enum Failed The run failed; see `Failure`.
   type State is (Idle, Accepted, Capturing, Simulating, Finalizing, Completed, Failed);

   --  Why a run failed.
   --  @enum None No failure.
   --  @enum Capture_Failed Reading the input failed.
   --  @enum Incomplete_Replay The stored observations do not cover the
   --    replay (`Market.Replay.Incomplete_Coverage`).
   --  @enum Simulation_Failed The simulation failed.
   --  @enum Finalization_Failed Hashing or projection failed.
   type Failure is (None, Capture_Failed, Incomplete_Replay, Simulation_Failed, Finalization_Failed);

   --  Run counter of the slot. A run is admitted only at the expected
   --  current revision, which then advances by one.
   type Revision is range 0 .. 2 ** 63 - 1;

   --  Elapsed time of each phase of a run.
   type Timings is array (Phase) of Ada.Real_Time.Time_Span;
end Research_Jobs;
