--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Ordered_Sets;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with GNAT.SHA256;
with System;

package body Market.Optimization.Sweeps is
   package P renames Backtest.Portfolios;
   package H renames GNAT.SHA256;
   use Ada.Real_Time;
   use Ada.Strings.Unbounded;

   package Seen is new Ada.Containers.Ordered_Sets (Digest);

   function Trim (Value : String) return String is
     (Ada.Strings.Fixed.Trim (Value, Ada.Strings.Left));

   procedure Frame (Hash : in out H.Context; Value : String) is
   begin
      H.Update (Hash, Trim (Value'Length'Image) & ":" & Value);
   end Frame;

   function Checked (Value : String) return String is
   begin
      if Value'Length not in 1 .. Max_Text or else
        (for some Ch of Value => Ch not in ' ' .. '~')
      then
         raise Invalid_Definition with "invalid_canonical_text";
      end if;
      return Value;
   end Checked;

   function Checked (Value : Unbounded_String) return String is
   begin
      if Length (Value) not in 1 .. Max_Text then
         raise Invalid_Definition with "invalid_canonical_text";
      end if;
      return Checked (To_String (Value));
   end Checked;

   procedure Insert_Unique (Set : in out Seen.Set; Value : Digest; Reason : String) is
      Position : Seen.Cursor;
      Inserted : Boolean;
   begin
      Set.Insert (Value, Position, Inserted);
      if not Inserted then
         raise Invalid_Definition with Reason;
      end if;
   end Insert_Unique;

   function Schedule_Digest (Schedule : Backtest.Execution_Schedule) return Digest is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-opening-schedule-v1");
      Frame (Hash, Trim (Schedule'Length'Image));
      for Opening of Schedule loop
         Frame (Hash, Opening.Day);
         Frame (Hash, Opening.Opens_At);
      end loop;
      return H.Digest (Hash);
   end Schedule_Digest;

   function Assumptions
     (Source : Provenance; Settings : P.Configuration; With_Account : Boolean) return H.Context
   is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, Checked (Source.Strategy));
      Frame (Hash, Checked (Source.Version));
      Frame (Hash, (if With_Account then "account" else "fixed"));
      Frame (Hash, (case Settings.Model is when P.Cash_Constrained_Next_Open => "cash-constrained-next-open"));
      Frame (Hash, Trim (P.Execution_Version'Image));
      Frame (Hash, Trim (P.Accounting_Version'Image));
      Frame (Hash, "scheduled-sample-returns-zero-risk-free-act365-v1");
      Frame (Hash, Trim (Settings.Starting_Capital'Image));
      Frame (Hash, Trim (Settings.Ceiling'Image));
      Frame (Hash, Trim (Settings.Commission.Fixed'Image));
      Frame (Hash, Trim (Settings.Commission.Rate'Image));
      Frame (Hash, Trim (Settings.Slippage'Image));
      Frame (Hash, Trim (Settings.Periods'Image));
      return Hash;
   end Assumptions;

   procedure Fail (Stage : String; Ordinal : Natural; Fault : Ada.Exceptions.Exception_Occurrence)
     with No_Return;

   procedure Fail (Stage : String; Ordinal : Natural; Fault : Ada.Exceptions.Exception_Occurrence) is
   begin
      raise Candidate_Failure with Stage & " ordinal=" & Trim (Ordinal'Image) &
        " cause=" & Ada.Exceptions.Exception_Name (Fault);
   end Fail;

   --  Use an anonymous access formal so adapters can borrow their local
   --  dispatch function without extending its accessibility.
   function Execute
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : P.Configuration; Measure, With_Account : Boolean;
      Run_One : not null access function
        (Item : Parameters; Replay_Input : not null access constant Replay.Snapshot;
         Openings : Backtest.Execution_Schedule; Finance : P.Configuration) return P.Result)
      return Experiment
   is
      function Grid_Of return Grid is
         function Read_Shape return Extents is
         begin
            return Shape (Values);
         exception
            when Fault : others => Fail ("shape", 0, Fault);
         end Read_Shape;
      begin
         return Create_Grid (Read_Shape);
      end Grid_Of;

      function Read_Axis (Axis : Positive; Index : Natural) return String is
      begin
         return Axis_Field (Values, Axis, Index);
      exception
         when Fault : others => Fail ("axis", 0, Fault);
      end Read_Axis;

      function Build_Row (Shape : Grid; Ordinal : Positive) return Parameters is
      begin
         return Build (Values, At_Ordinal (Shape, Ordinal));
      exception
         when Fault : others => Fail ("build", Ordinal, Fault);
      end Build_Row;

      function Encode (Item : Parameters; Ordinal : Positive) return String is
      begin
         return Canonical (Item);
      exception
         when Fault : others => Fail ("canonical", Ordinal, Fault);
      end Encode;

      function Accepted (Item : Parameters; Ordinal : Positive) return Boolean is
      begin
         return Admit (Item, Settings);
      exception
         when Fault : others => Fail ("validation", Ordinal, Fault);
      end Accepted;

      Shape : constant Grid := Grid_Of;
      Cost : constant Positive := Positive'Max (1, Replay.Series_Count (Input.all) * Replay.Release_Count (Input.all));

      function Checked_Size return Natural is
         Size : constant Natural := Count (Shape);
      begin
         if Size > Limits.Candidates or else Size > Limits.Slot_Releases / Cost then
            raise Limit_Exceeded with "experiment_budget";
         end if;
         return Size;
      end Checked_Size;

      Size : constant Natural := Checked_Size;
      Definition, Results : H.Context := H.Initial_Context;
      Finance : Digest;
      Admitted : array (1 .. Size) of Boolean;

      procedure Execute_Row (Item : in out Experiment; Ordinal : Positive) is
         Row : Rows.Reference_Type := Item.Data.Reference (Ordinal);
         Started : Time := (if Measure then Clock else Time_First);
         Trace_Hash, Run_Hash : H.Context := H.Initial_Context;
         Trace : Digest;

         procedure Feed_Trace (Bytes : String) is
         begin
            H.Update (Trace_Hash, Bytes);
         end Feed_Trace;

         procedure Lap (Total : in out Duration) is
         begin
            if Measure then
               declare
                  Now : constant Time := Clock;
               begin
                  Total := Total + To_Duration (Now - Started);
                  Started := Now;
               end;
            end if;
         end Lap;
      begin
         --  Enclose elaboration and finalization of the per-run result in
         --  the candidate handler, not just statements after elaboration.
         declare
            Run : constant P.Result := Run_One (Row.Settings, Input, Schedule, Settings);
         begin
            Lap (Item.Timing.Simulation);
            P.Write_Trace (Run, Feed_Trace'Access);
            Trace := H.Digest (Trace_Hash);
            Lap (Item.Timing.Trace_Hashing);
            Frame (Run_Hash, "market-optimization-execution-v1");
            Frame (Run_Hash, Row.Configuration_ID);
            Frame (Run_Hash, Item.Replay_Hash);
            Frame (Run_Hash, Item.Opening_Hash);
            Frame (Run_Hash, Trace);
            Row.Result := (True, P.Summary (Run), Settings.Starting_Capital, Trace, H.Digest (Run_Hash));
            Lap (Item.Timing.Summary);
         end;
         Item.Executed := Item.Executed + 1;
         Frame (Results, "executed");
         Frame (Results, Row.Result.Identity);
         Frame (Results, Trace);
      exception
         when Fault : others => Fail ("execution", Ordinal, Fault);
      end Execute_Row;
   begin
      P.Check_Configuration (Input.all, Schedule, Settings);
      Finance := H.Digest (Assumptions (Source, Settings, With_Account));

      return Item : Experiment do
         Item.Replay_Hash := Replay.Digest (Input.all);
         Item.Opening_Hash := Schedule_Digest (Schedule);
         Item.Timing.Measured := Measure;
         Frame (Definition, "market-optimization-definition-v1");
         Frame (Definition, Finance);
         Frame (Definition, Item.Replay_Hash);
         Frame (Definition, Item.Opening_Hash);
         Frame (Definition, Checked (Source.Policy));
         Item.Source := Source;
         Frame (Definition, Trim (Limits.Candidates'Image));
         Frame (Definition, Trim (Limits.Slot_Releases'Image));
         declare
            Axis_Lengths : constant Extents := Shape_Of (Shape);
            Names : Seen.Set;
         begin
            Frame (Definition, Trim (Axis_Lengths'Length'Image));
            for Axis in Axis_Lengths'Range loop
               declare
                  Name : constant String := Checked (Read_Axis (Axis, 0));
                  Axis_Values : Seen.Set;
               begin
                  Insert_Unique (Names, H.Digest (Name), "duplicate_axis_name");
                  Frame (Definition, Name);
                  Frame (Definition, Trim (Axis_Lengths (Axis)'Image));
                  for Index in 1 .. Axis_Lengths (Axis) loop
                     declare
                        Value : constant String := Checked (Read_Axis (Axis, Index));
                     begin
                        Insert_Unique (Axis_Values, H.Digest (Value), "duplicate_axis_value");
                        Frame (Definition, Value);
                     end;
                  end loop;
               end;
            end loop;
         end;

         Frame (Definition, Trim (Size'Image));
         Item.Data.Reserve_Capacity (Ada.Containers.Count_Type (Size));
         declare
            Configurations : Seen.Set;
         begin
            for Ordinal in 1 .. Size loop
               declare
                  Params : constant Parameters := Build_Row (Shape, Ordinal);
                  Parameter_Text : constant String := Checked (Encode (Params, Ordinal));
                  Param_Hash, Config_Hash : H.Context := H.Initial_Context;
                  Param_ID, Config_ID : Digest;
               begin
                  Frame (Param_Hash, "market-optimization-parameters-v1");
                  Frame (Param_Hash, Parameter_Text);
                  Param_ID := H.Digest (Param_Hash);
                  Frame (Config_Hash, "market-optimization-configuration-v1");
                  Frame (Config_Hash, Finance);
                  Frame (Config_Hash, Param_ID);
                  Config_ID := H.Digest (Config_Hash);
                  Admitted (Ordinal) := Accepted (Params, Ordinal);
                  if Admitted (Ordinal) then
                     Insert_Unique (Configurations, Config_ID, "duplicate_configuration ordinal=" & Trim (Ordinal'Image));
                  end if;
                  Frame (Definition, Config_ID);
                  Frame (Definition, (if Admitted (Ordinal) then "admitted" else "excluded"));
                  Item.Data.Append (Candidate'(Ordinal, Params, Param_ID, Config_ID, (Executed => False)));
               end;
            end loop;
         end;

         Item.Definition := H.Digest (Definition);
         Frame (Results, "market-optimization-completed-v1");
         Frame (Results, Item.Definition);
         for Ordinal in 1 .. Size loop
            if Admitted (Ordinal) then
               Execute_Row (Item, Ordinal);
            else
               Frame (Results, "excluded");
            end if;
         end loop;
         Item.Identity := H.Digest (Results);
      end return;
   end Execute;

   function Run_Fixed
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : P.Configuration;
      Create : not null access function (Item : Parameters; Finance : P.Configuration) return Strategies.Strategy'Class;
      Measure : Boolean := False) return Experiment
   is
      function Run_One
        (Item : Parameters; Replay_Input : not null access constant Replay.Snapshot;
         Openings : Backtest.Execution_Schedule; Finance : P.Configuration) return P.Result
      is
         Self : Strategies.Strategy'Class := Create (Item, Finance);
      begin
         return P.Run (Replay_Input, Self, Openings, Finance);
      end Run_One;
   begin
      return Execute (Values, Source, Limits, Input, Schedule, Settings, Measure, False, Run_One'Access);
   end Run_Fixed;

   function Run_Account
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : P.Configuration;
      Create : not null access function (Item : Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
      Measure : Boolean := False) return Experiment
   is
      function Run_One
        (Item : Parameters; Replay_Input : not null access constant Replay.Snapshot;
         Openings : Backtest.Execution_Schedule; Finance : P.Configuration) return P.Result
      is
         Self : P.Account_Strategy'Class := Create (Item, Finance);
      begin
         return P.Run_With_Account (Replay_Input, Self, Openings, Finance);
      end Run_One;
   begin
      return Execute (Values, Source, Limits, Input, Schedule, Settings, Measure, True, Run_One'Access);
   end Run_Account;

   function Count (Item : Experiment) return Natural is (Natural (Item.Data.Length));
   function Completed (Item : Experiment) return Natural is (Item.Executed);
   function Candidate_At (Item : Experiment; Ordinal : Positive) return Candidate is (Item.Data.Element (Ordinal));
   function Declared_Source (Item : Experiment) return Provenance is (Item.Source);
   function Replay_ID (Item : Experiment) return Digest is (Item.Replay_Hash);
   function Opening_ID (Item : Experiment) return Digest is (Item.Opening_Hash);
   function Definition_ID (Item : Experiment) return Digest is (Item.Definition);
   function Result_ID (Item : Experiment) return Digest is (Item.Identity);
   function Profile (Item : Experiment) return Timings is (Item.Timing);
   function Summary_Bytes (Item : Experiment) return Long_Long_Integer is
     (Long_Long_Integer (Count (Item)) * ((Candidate'Object_Size + System.Storage_Unit - 1) / System.Storage_Unit));
end Market.Optimization.Sweeps;