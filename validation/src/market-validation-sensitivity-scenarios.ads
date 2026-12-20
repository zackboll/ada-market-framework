--  SPDX-License-Identifier: Apache-2.0

private with Ada.Containers.Vectors;
private with Ada.Strings.Bounded;
with Market.Backtest.Costs;
with Market.Backtest.Intraday.Portfolios;
with Market.Optimization;

package Market.Validation.Sensitivity.Scenarios is
   --  Own explicit ordered cost scenarios, independently of any replay or strategy.

   --  Hard ceiling on stored cost scenarios, in addition to the caller limit.
   Max_Scenarios : constant := Optimization.Max_Candidates;

   --  Maximum printable ASCII bytes in an explicit identifier or display label.
   Max_Text : constant := 96;

   --  Bad text, empty set, invalid baseline ordinal or duplicate identifier/policy.
   Invalid_Scenario : exception;

   --  Only the execution assumptions varied by a scenario.
   type Policy is record
      --  Fixed USD quanta and integral proportional basis points per successful fill.
      Commission : Backtest.Costs.Commission;
      --  Adverse integral basis points, applied once to the admitted open.
      Slippage : Backtest.Costs.Slippage_Rate;
   end record;

   --  Copyable scenario definition with a separately owned display label.
   --  Default initialization has no valid identity and cannot enter a set.
   type Scenario is private;

   --  Construct a scenario without picking a baseline.
   --  @param Costs Effective commission and slippage settings.
   --  @param Identifier Optional printable ASCII name; empty derives an ID from Costs.
   --  @param Label Optional printable ASCII description; never hashed.
   --  @return Scenario with a versioned SHA-256 identifier.
   --  @exception Invalid_Scenario Identifier or Label exceeds Max_Text or is not printable ASCII.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   function Create (Costs : Policy; Identifier : String := ""; Label : String := "") return Scenario;

   --  Read the varied cost settings.
   --  @param Item Validated definition.
   --  @return Copied effective cost policy.
   function Costs_Of (Item : Scenario) return Policy;

   --  Read the display description.
   --  @param Item Validated definition.
   --  @return Independent label, possibly empty.
   function Label_Of (Item : Scenario) return String;

   --  Read the stable, versioned scenario identifier.
   --  @param Item Validated definition.
   --  @return Lowercase SHA-256, independent of display label and ordinal.
   function Identity (Item : Scenario) return Optimization.Digest;

   --  Ordered explicit scenarios supplied by the caller.
   type Definitions is array (Positive range <>) of Scenario;

   --  Copyable, nonempty, validated ordered set; serialize access to each object.
   type Scenario_Set (<>) is private;

   --  Admit explicit scenarios and designate a baseline, without choosing one by cost.
   --  @param Items Definitions in traversal order (array lower bound is not semantic).
   --  @param Baseline One-based ordinal in traversal order.
   --  @param Limit Explicit caller ceiling; the hard ceiling still applies.
   --  @return Owned set, retaining labels but excluding them from its identity.
   --  @exception Invalid_Scenario Empty set, bad baseline ordinal, uninitialized definition or duplicate policy/ID.
   --  @exception Limit_Exceeded Count exceeds either ceiling.
   function Create_Set (Items : Definitions; Baseline : Positive; Limit : Natural) return Scenario_Set;

   --  Ordered fixed commission axis, in exact USD quanta.
   type Fixed_Values is array (Positive range <>) of Backtest.Money.Amount;
   --  Ordered proportional commission axis, in integral basis points.
   type Commission_Values is array (Positive range <>) of Backtest.Costs.Commission_Rate;
   --  Ordered adverse slippage axis, in integral basis points.
   type Slippage_Values is array (Positive range <>) of Backtest.Costs.Slippage_Rate;

   --  Make a Cartesian grid; slippage varies fastest, fixed commission slowest.
   --  @param Fixed Fixed commission values in caller order.
   --  @param Proportional Proportional commission values in caller order.
   --  @param Slippage Adverse slippage values in caller order.
   --  @param Baseline One-based grid ordinal, not necessarily cheapest.
   --  @param Limit Explicit caller ceiling, checked before enumerating the product.
   --  @return Owned scenarios with cost-derived identifiers and empty labels.
   --  @exception Invalid_Scenario Empty axis, duplicate axis value or bad baseline ordinal.
   --  @exception Invalid_Commission (Market.Backtest.Costs) Invalid fixed commission.
   --  @exception Limit_Exceeded (Market.Validation or Market.Optimization) Grid exceeds either ceiling.
   function Grid
     (Fixed : Fixed_Values; Proportional : Commission_Values; Slippage : Slippage_Values;
      Baseline : Positive; Limit : Natural) return Scenario_Set;

   --  Count definitions.
   --  @param Item Admitted set.
   --  @return Positive number of scenarios, including the baseline.
   function Count (Item : Scenario_Set) return Positive;

   --  Read the caller-designated baseline.
   --  @param Item Admitted set.
   --  @return One-based ordinal.
   function Baseline_Of (Item : Scenario_Set) return Positive;

   --  Read an owned scenario definition.
   --  @param Item Admitted set.
   --  @param Ordinal One-based position within the set.
   --  @return Copied definition and display label.
   --  @exception Constraint_Error Ordinal exceeds Count (Item).
   function At_Ordinal (Item : Scenario_Set; Ordinal : Positive) return Scenario;

   --  Replace only the two cost settings in a portfolio configuration.
   --  @param Item Admitted set.
   --  @param Ordinal One-based scenario position.
   --  @param Settings Common portfolio assumptions, whose cost values are ignored.
   --  @return Independent effective configuration.
   --  @exception Constraint_Error Ordinal exceeds Count (Item).
   function Apply
     (Item : Scenario_Set; Ordinal : Positive; Settings : Backtest.Portfolios.Configuration)
      return Backtest.Portfolios.Configuration;

   --  Replace only the two cost settings in a minute portfolio configuration.
   --  Funding, target ceiling and execution model are copied unchanged; no
   --  daily execution setting is involved.
   --  @param Item Admitted set.
   --  @param Ordinal One-based scenario position.
   --  @param Settings Common minute portfolio assumptions, whose cost values are ignored.
   --  @return Independent effective minute configuration.
   --  @exception Constraint_Error Ordinal exceeds Count (Item).
   function Apply
     (Item : Scenario_Set; Ordinal : Positive; Settings : Backtest.Intraday.Portfolios.Configuration)
      return Backtest.Intraday.Portfolios.Configuration;

   --  Identify the ordered effective definitions and baseline designation.
   --  @param Item Admitted set.
   --  @return Versioned SHA-256; no labels, limits or runtime data are included.
   function Identity (Item : Scenario_Set) return Optimization.Digest;

private
   --  Label text of at most `Max_Text` characters.
   package Labels is new Ada.Strings.Bounded.Generic_Bounded_Length (Max_Text);

   --  A default object has the all-blank identity, which `Create_Set` rejects
   --  as uninitialized; `Create` always stores a SHA-256.
   --  @field Costs Effective commission and slippage.
   --  @field ID The named identity, or the digest of Costs when unnamed.
   --  @field Display Label; never hashed.
   type Scenario is record
      Costs : Policy := ((0, 0), 0);
      ID : Optimization.Digest := (others => ' ');
      Display : Labels.Bounded_String;
   end record;

   --  Scenarios in traversal order, indexed by scenario ordinal.
   package Rows is new Ada.Containers.Vectors (Positive, Scenario);

   --  Only `Create_Set` (also used by `Grid`) creates a set (unknown
   --  discriminants), so every set holds at least one scenario, unique
   --  identities and unique effective policies, and a baseline within it.
   --  @field Data Scenarios in caller order; ordinal I is element I.
   --  @field Baseline Ordinal of the designated baseline, at most the count.
   --  @field ID Set identity: the baseline ordinal and count, then each
   --    scenario's identity and policy digest in order.
   type Scenario_Set is record
      Data : Rows.Vector;
      Baseline : Positive;
      ID : Optimization.Digest;
   end record;
end Market.Validation.Sensitivity.Scenarios;