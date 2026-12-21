--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Containers.Ordered_Sets;
with GNAT.SHA256;

package body Market.Validation.Sensitivity.Scenarios is
   package H renames GNAT.SHA256;
   package Seen is new Ada.Containers.Ordered_Sets (Optimization.Digest);

   function Policy_ID (Costs : Policy) return Optimization.Digest is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-sensitivity-cost-v1");
      Frame (Hash, Trim (Costs.Commission.Fixed'Image));
      Frame (Hash, Trim (Costs.Commission.Rate'Image));
      Frame (Hash, Trim (Costs.Slippage'Image));
      return H.Digest (Hash);
   end Policy_ID;

   function Create (Costs : Policy; Identifier : String := ""; Label : String := "") return Scenario is
      Hash : H.Context := H.Initial_Context;
      function Valid (Text : String) return Boolean is
        (Text'Length <= Max_Text and then (for all Ch of Text => Ch in ' ' .. '~'));
   begin
      Backtest.Costs.Validate (Costs.Commission);
      if not Valid (Identifier) or else not Valid (Label) then
         raise Invalid_Scenario with "scenario_text";
      end if;
      if Identifier = "" then
         return (Costs, Policy_ID (Costs), Labels.To_Bounded_String (Label));
      end if;
      Frame (Hash, "market-sensitivity-scenario-name-v1");
      Frame (Hash, Identifier);
      return (Costs, H.Digest (Hash), Labels.To_Bounded_String (Label));
   end Create;

   function Costs_Of (Item : Scenario) return Policy is (Item.Costs);
   function Label_Of (Item : Scenario) return String is (Labels.To_String (Item.Display));
   function Identity (Item : Scenario) return Optimization.Digest is (Item.ID);

   procedure Check_Size (Size : Natural; Baseline : Positive; Limit : Natural) is
   begin
      if Size > Natural'Min (Limit, Max_Scenarios) then
         raise Limit_Exceeded with "scenario_count_limit";
      elsif Baseline > Size then
         raise Invalid_Scenario with "scenario_baseline_outside_set";
      end if;
   end Check_Size;

   function Create_Set (Items : Definitions; Baseline : Positive; Limit : Natural) return Scenario_Set is
      Hash : H.Context := H.Initial_Context;
      IDs, Policies : Seen.Set;

      procedure Record_Unique (Values : in out Seen.Set; Value : Optimization.Digest; Reason : String) is
         Position : Seen.Cursor;
         Inserted : Boolean;
      begin
         Values.Insert (Value, Position, Inserted);
         if not Inserted then
            raise Invalid_Scenario with Reason;
         end if;
      end Record_Unique;
   begin
      Check_Size (Items'Length, Baseline, Limit);
      Frame (Hash, "market-sensitivity-scenario-set-v1");
      Frame (Hash, Trim (Baseline'Image));
      Frame (Hash, Trim (Items'Length'Image));
      return Result : Scenario_Set do
         Result.Baseline := Baseline;
         Result.Data.Reserve_Capacity (Ada.Containers.Count_Type (Items'Length));
         for Item of Items loop
            declare
               Effective : constant Optimization.Digest := Policy_ID (Item.Costs);
            begin
               if Item.ID = (Item.ID'Range => ' ') then
                  raise Invalid_Scenario with "uninitialized_scenario";
               end if;
               Record_Unique (IDs, Item.ID, "duplicate_scenario_id");
               Record_Unique (Policies, Effective, "duplicate_scenario_costs");
               Frame (Hash, Item.ID);
               Frame (Hash, Effective);
               Result.Data.Append (Item);
            end;
         end loop;
         Result.ID := H.Digest (Hash);
      end return;
   end Create_Set;

   function Grid
     (Fixed : Fixed_Values; Proportional : Commission_Values; Slippage : Slippage_Values;
      Baseline : Positive; Limit : Natural) return Scenario_Set
   is
   begin
      if Fixed'Length = 0 or else Proportional'Length = 0 or else Slippage'Length = 0 then
         raise Invalid_Scenario with "empty_scenario_axis";
      end if;
      declare
         Shape : constant Optimization.Grid :=
           Optimization.Create_Grid ([Fixed'Length, Proportional'Length, Slippage'Length]);
         Size : constant Natural := Optimization.Count (Shape);
      begin
         Check_Size (Size, Baseline, Limit);
         declare
            Items : Definitions (1 .. Size);
            Ordinal : Natural := 0;
         begin
            for Fee of Fixed loop
               for Rate of Proportional loop
                  for Slip of Slippage loop
                     Ordinal := Ordinal + 1;
                     Items (Ordinal) := Create (((Fee, Rate), Slip));
                  end loop;
               end loop;
            end loop;
            return Create_Set (Items, Baseline, Limit);
         end;
      end;
   end Grid;

   function Count (Item : Scenario_Set) return Positive is (Positive (Item.Data.Length));
   function Baseline_Of (Item : Scenario_Set) return Positive is (Item.Baseline);
   function At_Ordinal (Item : Scenario_Set; Ordinal : Positive) return Scenario is (Item.Data (Ordinal));
   function Apply (Item : Scenario_Set; Ordinal : Positive; Settings : Backtest.Portfolios.Configuration)
                   return Backtest.Portfolios.Configuration is
      Costs : constant Policy := Item.Data (Ordinal).Costs;
   begin
      return (Settings with delta Commission => Costs.Commission, Slippage => Costs.Slippage);
   end Apply;
   function Apply (Item : Scenario_Set; Ordinal : Positive; Settings : Backtest.Intraday.Portfolios.Configuration)
                   return Backtest.Intraday.Portfolios.Configuration is
      Costs : constant Policy := Item.Data (Ordinal).Costs;
   begin
      return (Settings with delta Commission => Costs.Commission, Slippage => Costs.Slippage);
   end Apply;
   function Identity (Item : Scenario_Set) return Optimization.Digest is (Item.ID);
end Market.Validation.Sensitivity.Scenarios;