--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Allocation;
with Market.Backtest.Portfolios;
with Market.Backtest.Sizing;
with Market.Indicators.SMA;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;

package Optimization_Allocation is
   --  Invented SMA allocation rule for examples and qualification, not investment advice.

   --  Effective settings for one strategy instance.
   type Parameters is record
      --  Fast window in present closes.
      Fast : Market.Indicators.Period_Type;
      --  Slow window in present closes (strictly larger than Fast).
      Slow : Market.Indicators.Period_Type;
      --  Desired position as basis points of the candidate's marked equity.
      Allocation : Market.Backtest.Sizing.Allocation_Rate;
      --  Minimum prospective settled cash in basis points of marked equity.
      Reserve : Market.Backtest.Sizing.Allocation_Rate;
      --  Individual exposure ceiling in basis points of marked equity.
      Individual : Market.Backtest.Sizing.Allocation_Rate;
      --  Aggregate long exposure ceiling in basis points of marked equity.
      Aggregate : Market.Backtest.Sizing.Allocation_Rate;
   end record;

   --  Explicitly ordered windows in present closes.
   type Periods is array (Positive range <>) of Market.Indicators.Period_Type;
   --  Explicitly ordered percentages in whole basis points.
   type Rates is array (Positive range <>) of Market.Backtest.Sizing.Allocation_Rate;

   --  Typed grid plus constant exposure constraints.
   --  @field Fast_Count Number of fast periods.
   --  @field Slow_Count Number of slow periods.
   --  @field Allocation_Count Number of allocation rates.
   --  @field Reserve_Count Number of reserve rates.
   type Axes (Fast_Count, Slow_Count, Allocation_Count, Reserve_Count : Natural) is record
      --  Ordered fast windows.
      Fast : Periods (1 .. Fast_Count);
      --  Ordered slow windows.
      Slow : Periods (1 .. Slow_Count);
      --  Ordered desired position allocations.
      Allocation : Rates (1 .. Allocation_Count);
      --  Ordered minimum cash reserves.
      Reserve : Rates (1 .. Reserve_Count);
      --  Individual basis-point cap, constant across the grid.
      Individual : Market.Backtest.Sizing.Allocation_Rate;
      --  Aggregate basis-point cap, constant across the grid.
      Aggregate : Market.Backtest.Sizing.Allocation_Rate;
   end record;

   --  Four ordered axes: fast, slow, allocation, reserve.
   --  @param Values Typed axes to inspect.
   --  @return Axis lengths; reserve varies fastest.
   function Shape (Values : Axes) return Market.Optimization.Extents;
   --  Return the axis name or value as printable ASCII.
   --  @param Values Typed axes to inspect.
   --  @param Axis Position in Shape (1 through 4).
   --  @param Index Zero for the name; otherwise the one-based value index.
   --  @return Canonical field text.
   function Field (Values : Axes; Axis : Positive; Index : Natural) return String;
   --  Resolve a coordinate to effective typed settings.
   --  @param Values Axes and constant constraints.
   --  @param At_Index Four one-based value positions in Shape order.
   --  @return Copied windows, rates and constraints.
   function Build (Values : Axes; At_Index : Market.Optimization.Coordinates) return Parameters;
   --  Encode all effective values and units in a fixed field order.
   --  @param Item Candidate parameters.
   --  @return Canonical printable ASCII, including constant exposure caps.
   function Canonical (Item : Parameters) return String;
   --  Explicitly exclude windows where fast is not shorter than slow.
   --  @param Item Candidate parameters.
   --  @param Settings Portfolio assumptions; not used by this rule.
   --  @return True when Fast < Slow.
   function Valid (Item : Parameters; Settings : Market.Backtest.Portfolios.Configuration) return Boolean;

   --  Owns independently initialized SMA state per slot.
   type Instance is limited new Market.Backtest.Portfolios.Account_Strategy with private;
   --  Store settings before Start.
   --  @param Self Fresh strategy instance.
   --  @param Item Effective windows, sizing and exposure limits.
   --  @param Settings Portfolio ceiling and costs also used by allocation estimates.
   procedure Configure (Self : in out Instance; Item : Parameters; Settings : Market.Backtest.Portfolios.Configuration);
   --  Initialize all SMA state for this run.
   --  @param Self Configured instance.
   overriding procedure Start (Self : in out Instance);
   --  Plan against this candidate's settled cash and completed closing marks.
   --  @param Self Strategy instance owning indicator state.
   --  @param Batch Current completed release; missing observations do not update indicators.
   --  @param Account Causal pre-decision portfolio snapshot.
   --  @param Decisions Callback-owned target set; warm-up emits nothing.
   overriding procedure On_Account_Release
     (Self : in out Instance; Batch : Market.Replay.Batch; Account : Market.Backtest.Portfolios.Account_Snapshot;
      Decisions : in out Market.Strategies.Decision_Set);
   --  End the run without further proposals.
   --  @param Self Active or partly initialized instance.
   --  @param Outcome Completion or failure status.
   overriding procedure Finish (Self : in out Instance; Outcome : Market.Strategies.Run_Outcome);

   --  Typed experiment package for the invented rule.
   package Sweep is new Market.Optimization.Sweeps (Parameters, Axes, Shape, Field, Build, Canonical, Valid);
   --  Run an account-aware experiment with fresh strategy state per candidate.
   --  @param Values Ordered windows, allocations and constraints.
   --  @param Source Declared example implementation and validation policy.
   --  @param Limits Explicit candidate and workload budgets.
   --  @param Input Borrowed immutable synthetic replay.
   --  @param Schedule Explicit modeled openings.
   --  @param Settings Shared portfolio assumptions.
   --  @param Measure Enable aggregate timing measurements.
   --  @param Execution Sequential by default, or an explicit bounded worker policy.
   --  @return Completed experiment, independent of Input.
   function Run
     (Values : Axes; Source : Sweep.Provenance; Limits : Market.Optimization.Budget;
      Input : not null access constant Market.Replay.Snapshot; Schedule : Market.Backtest.Execution_Schedule;
       Settings : Market.Backtest.Portfolios.Configuration; Measure : Boolean := False;
       Execution : Market.Optimization.Execution_Policy := Market.Optimization.Sequential) return Sweep.Experiment;

private
   type Streams is array (1 .. Market.Replay.Max_Series) of Market.Indicators.SMA.State;
   type Instance is limited new Market.Backtest.Portfolios.Account_Strategy with record
      Params : Parameters;
      Limits : Market.Backtest.Allocation.Configuration;
      Fast, Slow : Streams;
   end record;
end Optimization_Allocation;