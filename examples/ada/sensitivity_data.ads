--  SPDX-License-Identifier: Apache-2.0

private with Ada.Strings.Unbounded;
with Market.Backtest.Portfolios;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;

package Sensitivity_Data is
   --  Invented four-release cycles and simple stateful strategies for examples.

   --  Admit an invented history; no I/O or real market observations.
   --  @param Input Snapshot to admit.
   --  @param Openings Output opening schedule, in chronological order.
   --  @param Losing_Cycle Index of a four-release cycle with a lower selling price; zero disables.
   --  @param Missing_Release One-based source release with no bar; zero disables.
   procedure Generate (Input : in out Market.Replay.Snapshot; Openings : out Market.Backtest.Execution_Schedule;
                       Losing_Cycle, Missing_Release : Natural := 0);

   --  Number of candidates on the synthetic share-target axis.
   --  @param Size Axis length; zero gives no candidates.
   --  @return Single axis of Size positions.
   function Shape (Size : Natural) return Market.Optimization.Extents;

   --  Give the name or canonical ordinal of the synthetic share-target axis.
   --  @param Size Axis length, unused.
   --  @param Axis Axis index, unused for this single-axis example.
   --  @param Index Zero for name; otherwise one-based value index.
   --  @return Stable name or value text.
   function Field (Size : Natural; Axis : Positive; Index : Natural) return String;

   --  Resolve a parameter ordinal; one buys a share, two stays in cash, and
   --  higher ordinals buy progressively smaller fractional quantities.
   --  @param Size Axis length, unused.
   --  @param Index One-based coordinates.
   --  @return Value on the synthetic target axis.
   function Build (Size : Natural; Index : Market.Optimization.Coordinates) return Positive;

   --  Canonically encode the synthetic parameter.
   --  @param Item Parameter ordinal.
   --  @return ASCII decimal ordinal.
   function Canonical (Item : Positive) return String;

   --  Admit all synthetic parameters.
   --  @param Item Parameter ordinal, unused.
   --  @param Finance Portfolio settings, unused.
   --  @return Always True.
   function Admit (Item : Positive; Finance : Market.Backtest.Portfolios.Configuration) return Boolean;

   --  Typed experiment over the single synthetic axis.
   package Sweep is new Market.Optimization.Sweeps (Positive, Natural, Shape, Field, Build, Canonical, Admit);

   --  Declared provenance shared by the two example factories.
   Source : constant Sweep.Provenance;

   --  Construct a fresh stateful fixed-share strategy.
   --  @param Item Synthetic parameter ordinal.
   --  @param Finance Effective finance settings, unused in fixed-share mode.
   --  @return Owned strategy with no observations yet.
   function Fixed (Item : Positive; Finance : Market.Backtest.Portfolios.Configuration)
                   return Market.Strategies.Strategy'Class;

   --  Construct a fresh account-aware strategy with a cash-budget target.
   --  @param Item Synthetic parameter ordinal.
   --  @param Finance Effective scenario settings, including fees and slippage.
   --  @return Owned strategy with no observations yet.
   function Account (Item : Positive; Finance : Market.Backtest.Portfolios.Configuration)
                     return Market.Backtest.Portfolios.Account_Strategy'Class;

private
   Source : constant Sweep.Provenance :=
     (Ada.Strings.Unbounded.To_Unbounded_String ("synthetic-cost-cycle"),
      Ada.Strings.Unbounded.To_Unbounded_String ("1"), Ada.Strings.Unbounded.To_Unbounded_String ("all"));
end Sensitivity_Data;