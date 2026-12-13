--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions;
with Ada.Finalization;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with GNAT.SHA256;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Optimization.Sweeps;
with Market.Optimization.Analysis.From_Sweeps;
with Market.Replay;
with Market.Strategies;
with Optimization_Allocation;
with Optimization_Data;

procedure Test_Optimization is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package H renames GNAT.SHA256;
   package M renames BT.Money;
   package O renames Market.Optimization;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package Alloc renames Optimization_Allocation;
   use type M.Amount, O.Coordinates, P.Report, S.Run_Outcome, S.Target_Quantity;

   Source_Reads : Natural;
   Input : aliased R.Snapshot;
   Openings : BT.Execution_Schedule (5 .. 28);
   Finance : constant P.Configuration := Optimization_Data.Finance;
   Grid : constant O.Grid := O.Create_Grid ([2, 3, 2]);
   Empty_Shape : constant O.Extents := [];
   Too_Wide : constant O.Extents (1 .. 17) := (others => 1);
   Fault : exception;

   type Mode is (Hold, Alternate);
   type Share_List is array (Positive range <>) of S.Target_Quantity;
   type Budget_List is array (Positive range <>) of O.Budget;
   type Settings is record
      Wait : Positive;
      Shares : S.Target_Quantity;
      Enabled : Boolean;
      Pattern : Mode;
   end record;
   type Scenario is (Normal, Reverse_Wait, Only_One, No_Candidates, Empty_Axis, Zero_Axes, Duplicate_Axis,
                     Duplicate_Params, Duplicate_Excluded, Shape_Fault, Axis_Fault, Canonical_Fault,
                     Build_Fault, Validation_Fault, Initialize_Fault, Configure_Fault, Start_Fault,
                     Release_Fault, Finish_Fault, Large);
   Test_Case : Scenario := Normal;
   Read_Only : Boolean := False;
   type Axes is record
      Case_Of : Scenario;
   end record;

   function Text (Value : String) return String is (Ada.Strings.Fixed.Trim (Value, Ada.Strings.Left));

   function Shape (Values : Axes) return O.Extents is
     ((if Read_Only then raise Program_Error else (case Values.Case_Of is
         when Zero_Axes => [], when Empty_Axis => [2, 0], when Only_One => [1],
         when Shape_Fault => raise Fault,
         when Large => [1_024], when others => [2, 2, 2, 2])));

   function Field (Values : Axes; Axis : Positive; Index : Natural) return String is
     (if Read_Only then raise Program_Error elsif Values.Case_Of = Axis_Fault then raise Fault else (case Axis is
        when 1 => (if Index = 0 then "wait" elsif Values.Case_Of = Reverse_Wait then Text (Integer'Image (3 - Index))
                   elsif Values.Case_Of = Duplicate_Axis then "1" else Text (Index'Image)),
        when 2 => (if Index = 0 then "shares" elsif Index = 1 then "1.25000000" else "2.50000000"),
        when 3 => (if Index = 0 then "enabled" elsif Index = 1 then "FALSE" else "TRUE"),
        when 4 => (if Index = 0 then "mode" elsif Index = 1 then "HOLD" else "ALTERNATE"),
        when others => raise Program_Error));

   function Build (Values : Axes; At_Index : O.Coordinates) return Settings is
   begin
      pragma Assert (not Read_Only);
      if Values.Case_Of = Build_Fault and then At_Index (4) = 2 then
         raise Fault with "not a validation exclusion";
      end if;
      if At_Index'Length <= 1 or else Values.Case_Of in Duplicate_Params | Duplicate_Excluded then
         return (if Values.Case_Of = Large then (At_Index (1), 1.25, False, Hold)
                 else (1, 1.25, True, Hold));
      end if;
      return ((if Values.Case_Of = Reverse_Wait then 3 - At_Index (1) else At_Index (1)),
              (if At_Index (2) = 1 then 1.25 else 2.50), At_Index (3) = 2, Mode'Val (At_Index (4) - 1));
   end Build;

   function Canonical (Item : Settings) return String is
     (if Read_Only then raise Program_Error
      elsif Test_Case = Canonical_Fault and then Item.Pattern = Alternate then raise Fault
      else Text (Item.Wait'Image) & "/" & Text (Item.Shares'Image) & "/" & Item.Enabled'Image & "/" & Item.Pattern'Image);

   Checked, Configured, Started, Finished, Failed, Created, Finalized, Active : Natural := 0;

   function Admit (Item : Settings; Settings : P.Configuration) return Boolean is
      pragma Unreferenced (Settings);
   begin
      pragma Assert (not Read_Only);
      Checked := Checked + 1;
      if Test_Case = Validation_Fault and then Checked = 2 then
         raise Fault;
      end if;
      return Test_Case /= No_Candidates and then Test_Case /= Duplicate_Excluded and then
        not (Item.Wait = 2 and then Item.Pattern = Alternate);
   end Admit;

   type Resource is new Ada.Finalization.Limited_Controlled with null record;
   overriding procedure Initialize (Self : in out Resource);
   overriding procedure Finalize (Self : in out Resource);

   overriding procedure Initialize (Self : in out Resource) is
   begin
      pragma Assert (Active = 0);
      if Test_Case = Initialize_Fault and then Created = 1 then
         raise Fault;
      end if;
      Active := Active + 1;
      Created := Created + 1;
   end Initialize;

   overriding procedure Finalize (Self : in out Resource) is
   begin
      Active := Active - 1;
      Finalized := Finalized + 1;
   end Finalize;

   type Instance is limited new S.Strategy with record
      Owned : Resource;
      Params : Settings;
      Releases : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Instance);
   overriding procedure Finish (Self : in out Instance; Outcome : S.Run_Outcome);
   overriding procedure On_Release (Self : in out Instance; Batch : R.Batch; Decisions : in out S.Decision_Set);

   procedure Configure (Self : in out Instance; Item : Settings; Finance : P.Configuration) is
      pragma Unreferenced (Finance);
   begin
      Configured := Configured + 1;
      if Test_Case = Configure_Fault and then Configured = 2 then
         raise Fault;
      end if;
      Self.Params := Item;
   end Configure;

   overriding procedure Start (Self : in out Instance) is
   begin
      pragma Assert (Self.Releases = 0);
      Started := Started + 1;
      if Test_Case = Start_Fault and then Started = 2 then
         raise Fault;
      end if;
   end Start;

   overriding procedure On_Release (Self : in out Instance; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      Seq : constant Positive := R.Information (Batch).Sequence;
   begin
      Self.Releases := Self.Releases + 1;
      pragma Assert (Self.Releases = Seq);
      if Test_Case = Release_Fault and then Started = 2 and then Seq = 3 then
         raise Fault;
      end if;
      if Self.Params.Enabled and then Seq >= Self.Params.Wait then
         for Slot in 1 .. R.Series_Count (Batch) loop
            if R.Available (Batch, Slot) then
               S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot),
                 (if Self.Params.Pattern = Alternate and then Seq mod 2 = 0 then 0.0 else Self.Params.Shares));
            end if;
         end loop;
      end if;
   end On_Release;

   overriding procedure Finish (Self : in out Instance; Outcome : S.Run_Outcome) is
   begin
      Finished := Finished + 1;
      if Outcome = S.Failed then
         Failed := Failed + 1;
      else
         pragma Assert (Self.Releases > 0);
      end if;
      if Test_Case = Finish_Fault and then Finished = 2 then
         raise Fault;
      end if;
   end Finish;

   package Sweep is new O.Sweeps (Settings, Axes, Shape, Field, Build, Canonical, Admit);
   package A renames O.Analysis;
   package Projection is new A.From_Sweeps (Sweep);
   use type Sweep.Outcome;

   function Create (Item : Settings; Finance : P.Configuration) return S.Strategy'Class is
   begin
      pragma Assert (not Read_Only);
      return Self : Instance do
         Configure (Self, Item, Finance);
      end return;
   end Create;

   function Run
     (Values : Axes; Source : Sweep.Provenance; Limits : O.Budget;
      Input : not null access constant R.Snapshot; Openings : BT.Execution_Schedule;
      Finance : P.Configuration; Measure : Boolean := False) return Sweep.Experiment is
     (Sweep.Run_Fixed (Values, Source, Limits, Input, Openings, Finance, Create'Access, Measure));
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("test-strategy"), To_Unbounded_String ("1"), To_Unbounded_String ("test-rule-v1"));
   Limits : constant O.Budget := (1_024, 60_000);

   function Detached return A.Assessment is
      Local_Input : aliased R.Snapshot;
      Local_Openings : BT.Execution_Schedule (1 .. 5);
      Reads : Natural;
   begin
      Optimization_Data.Generate (Local_Input, Local_Openings, 1, Reads);
      declare
         Local_Axes : constant Axes := (Case_Of => Normal);
         E : constant Sweep.Experiment := Run (Local_Axes, Source, Limits, Local_Input'Access, Local_Openings, Finance);
      begin
         return A.Evaluate (Projection.Capture (E), [others => <>]);
      end;
   end Detached;

   function Trace_Of (Item : P.Result) return O.Digest is
      Bytes : Unbounded_String;
      procedure Write (Part : String) is
      begin
         Append (Bytes, Part);
      end Write;
   begin
      P.Write_Trace (Item, Write'Access);
      return H.Digest (To_String (Bytes));
   end Trace_Of;

   procedure Expect_Candidate_Fault
     (Kind : Scenario; Stage : String; Runs, Completions, Failures : Natural; Ordinal : Natural := 2) is
   begin
      Test_Case := Kind;
      Checked := 0;
      Configured := 0;
      Started := 0;
      Finished := 0;
      Failed := 0;
      Created := 0;
      Finalized := 0;
      declare
         Item : constant Sweep.Experiment := Run ((Case_Of => Kind), Source, Limits, Input'Access, Openings, Finance);
      begin
         raise Program_Error with Sweep.Result_ID (Item);
      end;
   exception
      when E : Sweep.Candidate_Failure =>
         pragma Assert (Ada.Strings.Fixed.Index
           (Ada.Exceptions.Exception_Message (E), Stage & " ordinal=" & Text (Ordinal'Image) & " cause=") = 1);
         pragma Assert (Created = Runs and then Finalized = Runs and then Configured = Runs and then Active = 0);
         pragma Assert (Finished = Completions and then Started = Completions and then Failed = Failures);
   end Expect_Candidate_Fault;

begin
   declare
      Item : constant A.Assessment := Detached;
      Panel : constant A.Axis_Slice := A.Along (Item, 1, 4, A.Final_Equity);
   begin
      pragma Assert (A.Origin (Item) = Panel.Source.Identity and To_String (Panel.Axis_Name) = "mode" and
                     To_String (Panel.Values (2)) = "ALTERNATE" and Panel.Data (2).Ordinal = 2 and Panel.Data (2).Executed);
   end;
   declare
      Ordinal : Natural := 0;
   begin
      for I in 1 .. 2 loop
         for J in 1 .. 3 loop
            for K in 1 .. 2 loop
               Ordinal := Ordinal + 1;
               pragma Assert (O.At_Ordinal (Grid, Ordinal) = [I, J, K]);
            end loop;
         end loop;
      end loop;
      pragma Assert (O.Count (Grid) = Ordinal);
      pragma Assert (O.Count (O.Create_Grid (Empty_Shape)) = 1);
      pragma Assert (O.At_Ordinal (O.Create_Grid (Empty_Shape), 1)'Length = 0);
      pragma Assert (O.Count (O.Create_Grid ([4_096, 4_096, 0])) = 0);
      pragma Assert (O.At_Ordinal (O.Create_Grid ([9 => 1, 10 => 2]), 2) = [1, 2]);
   end;
   for Check in 1 .. 3 loop
      begin
         declare
            Bad : constant O.Grid := O.Create_Grid
              ((case Check is when 1 => [4_096, 4_096, 4_096], when 2 => [Natural'Last], when others => Too_Wide));
         begin
            raise Program_Error with O.Count (Bad)'Image;
         end;
      exception
         when O.Limit_Exceeded => null;
      end;
   end loop;

   Optimization_Data.Generate (Input, Openings, 2, Source_Reads, Missing => True);
   declare
      E : constant Sweep.Experiment := Run ((Case_Of => Normal), Source, Limits, Input'Access, Openings, Finance);
      Repeat_Run : constant Sweep.Experiment :=
        Run ((Case_Of => Normal), Source, Limits, Input'Access, Openings, Finance, Measure => True);
      Reordered : constant Sweep.Experiment :=
        Run ((Case_Of => Reverse_Wait), Source, Limits, Input'Access, Openings, Finance);
      One : constant Sweep.Experiment := Run ((Case_Of => Only_One), Source, Limits, Input'Access, Openings, Finance);
      Zero_Dim : constant Sweep.Experiment := Run ((Case_Of => Zero_Axes), Source, Limits, Input'Access, Openings, Finance);
      Empty : constant Sweep.Experiment := Run ((Case_Of => Empty_Axis), Source, (0, 0), Input'Access, Openings, Finance);
      Ordinal : Natural := 0;
   begin
      pragma Assert (Sweep.Axis_Field_At (E, 1, 0) = "wait" and Sweep.Axis_Field_At (E, 1, 2) = "2");
      pragma Assert (Sweep.Axis_Field_At (Reordered, 1, 1) = "2" and Sweep.Axis_Field_At (Empty, 2, 0) = "shares");
      pragma Assert (Sweep.Axis_Field_At (E, 3, 0) = "enabled" and Sweep.Axis_Field_At (E, 3, 2) = "TRUE");
      Read_Only := True;
      declare
         Before_Starts : constant Natural := Started;
         Before_Finishes : constant Natural := Finished;
         Analysis : constant A.Assessment := A.Evaluate (Projection.Capture (E), [others => <>]);
         Panel : constant A.Rectangle := A.Slice (Analysis, 4, 2, [2, 1], A.Sharpe);
      begin
         pragma Assert (To_String (Panel.First_Name) = "mode" and To_String (Panel.First_Values (2)) = "ALTERNATE"
            and To_String (Panel.Second_Name) = "shares" and To_String (Panel.Second_Values (2)) = "2.50000000");
         pragma Assert (Panel.Data (1, 1).Ordinal = 9 and Panel.Data (1, 2).Ordinal = 13 and
            Panel.Data (2, 1).Ordinal = 10 and Panel.Data (2, 2).Ordinal = 14);
         pragma Assert (Panel.Data (1, 1).Executed and not Panel.Data (2, 1).Executed);
         pragma Assert (Started = Before_Starts and Finished = Before_Finishes);
      end;
      Read_Only := False;
      pragma Assert (Sweep.Count (E) = 16 and then Sweep.Completed (E) = 12);
      pragma Assert (Sweep.Result_ID (E) = Sweep.Result_ID (Repeat_Run) and then Sweep.Profile (Repeat_Run).Measured);
      pragma Assert (Sweep.Definition_ID (E) /= Sweep.Definition_ID (Reordered));
      pragma Assert (Sweep.Result_ID (E) /= Sweep.Result_ID (Reordered));
      pragma Assert (Sweep.Completed (One) = 1 and then Sweep.Count (One) = 1);
      pragma Assert (Sweep.Count (Empty) = 0 and then Sweep.Completed (Empty) = 0);
      pragma Assert (Sweep.Count (Zero_Dim) = 1 and then Sweep.Completed (Zero_Dim) = 1);
      pragma Assert (Sweep.Definition_ID (One) /= Sweep.Definition_ID (Zero_Dim));
      pragma Assert (Sweep.Replay_ID (E) = R.Digest (Input) and then Source_Reads = 2);
      Put_Line ("replay " & Sweep.Replay_ID (E));
      Put_Line ("opening " & Sweep.Opening_ID (E));
      Put_Line ("definition " & Sweep.Definition_ID (E));
      Put_Line ("completed " & Sweep.Result_ID (E));
      for Wait in 1 .. 2 loop
         for Shares of Share_List'([1.25, 2.50]) loop
            for Enabled in Boolean loop
               for Pattern in Mode loop
                  Ordinal := Ordinal + 1;
                  declare
                     Params : constant Settings := (Wait, Shares, Enabled, Pattern);
                     Row : constant Sweep.Candidate := Sweep.Candidate_At (E, Ordinal);
                     Other : constant Sweep.Candidate :=
                       Sweep.Candidate_At (Reordered, (if Wait = 1 then Ordinal + 8 else Ordinal - 8));
                  begin
                     pragma Assert (Row.Ordinal = Ordinal and then Row.Settings = Params);
                     pragma Assert (Row.Result = Sweep.Outcome_At (E, Ordinal));
                     pragma Assert (Row.Result.Executed = (Wait /= 2 or else Pattern /= Alternate));
                     pragma Assert (Row.Configuration_ID = Other.Configuration_ID and then Row.Result = Other.Result);
                     if Row.Result.Executed then
                        declare
                           Strategy : Instance;
                        begin
                           Configure (Strategy, Params, Finance);
                           declare
                              Direct : constant P.Result := P.Run (Input'Access, Strategy, Openings, Finance);
                              Report : P.Report renames Row.Result.Report;
                           begin
                              pragma Assert (Report = P.Summary (Direct) and then Row.Result.Trace = Trace_Of (Direct));
                              pragma Assert (Row.Result.Starting_Capital = Finance.Starting_Capital);
                              pragma Assert (Report.Final.Equity = Report.Final.Cash + Report.Final.Market_Value);
                              pragma Assert (Report.Metrics.Net_Profit = Report.Final.Realized + Report.Final.Unrealized);
                              pragma Assert (Report.Missing_Openings = 2);
                              if not Enabled then
                                 pragma Assert (Report.Final.Equity = Finance.Starting_Capital and then
                                                not Report.Metrics.Sharpe.Available and then Report.Buys = 0);
                              elsif Pattern = Hold then
                                 pragma Assert (Report.Metrics.Stale_Valuations = 1 and then Report.Buys = 2);
                              end if;
                           end;
                        end;
                        Put_Line ("row " & Text (Ordinal'Image) & " " & Row.Parameter_ID & " " & Row.Configuration_ID &
                                  " " & Row.Result.Trace & " " & Row.Result.Identity);
                     else
                        Put_Line ("row " & Text (Ordinal'Image) & " " & Row.Parameter_ID & " " & Row.Configuration_ID);
                     end if;
                  end;
               end loop;
            end loop;
         end loop;
      end loop;
   end;

   for Kind in No_Candidates .. Duplicate_Excluded loop
      Test_Case := Kind;
      Created := 0;
      begin
         declare
            E : constant Sweep.Experiment := Run ((Case_Of => Kind), Source, Limits, Input'Access, Openings, Finance);
         begin
            pragma Assert (Kind in No_Candidates | Empty_Axis | Zero_Axes | Duplicate_Excluded);
            pragma Assert (Sweep.Completed (E) = (if Kind = Zero_Axes then 1 else 0));
         end;
      exception
         when Sweep.Invalid_Definition => pragma Assert (Kind in Duplicate_Axis | Duplicate_Params);
      end;
      pragma Assert (Created = (if Kind = Zero_Axes then 1 else 0));
   end loop;

   for Limit of Budget_List'([(15, 60_000), (16, 767)]) loop
      Checked := 0;
      begin
         declare
            E : constant Sweep.Experiment := Run ((Case_Of => Normal), Source, Limit, Input'Access, Openings, Finance);
         begin
            raise Program_Error with Sweep.Result_ID (E);
         end;
      exception
         when O.Limit_Exceeded => pragma Assert (Checked = 0);
      end;
   end loop;

   declare
      Bad_Openings : BT.Execution_Schedule := Openings;
   begin
      Bad_Openings (Bad_Openings'First).Opens_At := "2024-01-01T23:00:00Z";
      declare
         E : constant Sweep.Experiment := Run ((Case_Of => Empty_Axis), Source, (0, 0), Input'Access, Bad_Openings, Finance);
      begin
         raise Program_Error with Sweep.Result_ID (E);
      end;
   exception
      when BT.Invalid_Configuration => null;
   end;

   Expect_Candidate_Fault (Build_Fault, "build", 0, 0, 0);
   Expect_Candidate_Fault (Shape_Fault, "shape", 0, 0, 0, Ordinal => 0);
   Expect_Candidate_Fault (Axis_Fault, "axis", 0, 0, 0, Ordinal => 0);
   Expect_Candidate_Fault (Canonical_Fault, "canonical", 0, 0, 0);
   Expect_Candidate_Fault (Validation_Fault, "validation", 0, 0, 0);
   Expect_Candidate_Fault (Initialize_Fault, "execution", 1, 1, 0);
   Expect_Candidate_Fault (Configure_Fault, "execution", 2, 1, 0);
   Expect_Candidate_Fault (Start_Fault, "execution", 2, 2, 1);
   Expect_Candidate_Fault (Release_Fault, "execution", 2, 2, 1);
   Expect_Candidate_Fault (Finish_Fault, "execution", 2, 2, 0);
   Test_Case := Normal;

   declare
      Other_Input : aliased R.Snapshot;
      Other_Openings : BT.Execution_Schedule (Openings'Range);
      Reads : Natural;
      Base : constant Sweep.Experiment := Run ((Case_Of => Only_One), Source, Limits, Input'Access, Openings, Finance);
      Periods : constant P.Configuration := (Finance with delta Periods => 251);
      Changed_Finance : constant Sweep.Experiment :=
        Run ((Case_Of => Only_One), Source, Limits, Input'Access, Openings, Periods);
      Changed_Policy : constant Sweep.Experiment := Run
        ((Case_Of => Only_One), (Source with delta Policy => To_Unbounded_String ("test-rule-v2")),
         Limits, Input'Access, Openings, Finance);
      Changed_Version : constant Sweep.Experiment := Run
        ((Case_Of => Only_One), (Source with delta Version => To_Unbounded_String ("2")),
         Limits, Input'Access, Openings, Finance);
   begin
      Optimization_Data.Generate (Other_Input, Other_Openings, 2, Reads, Missing => True, Shift => 1);
      declare
         Changed_Data : constant Sweep.Experiment :=
           Run ((Case_Of => Only_One), Source, Limits, Other_Input'Access, Other_Openings, Finance);
      begin
         pragma Assert (Sweep.Replay_ID (Base) /= Sweep.Replay_ID (Changed_Data));
         pragma Assert (Sweep.Definition_ID (Base) /= Sweep.Definition_ID (Changed_Data));
         pragma Assert (Sweep.Candidate_At (Base, 1).Configuration_ID = Sweep.Candidate_At (Changed_Data, 1).Configuration_ID);
         pragma Assert (Sweep.Candidate_At (Base, 1).Result.Identity /= Sweep.Candidate_At (Changed_Data, 1).Result.Identity);
      end;
      Other_Openings (5).Opens_At := Other_Openings (5).Day & "T15:00:00Z";
      declare
         Changed_Schedule : constant Sweep.Experiment :=
           Run ((Case_Of => Only_One), Source, Limits, Input'Access, Other_Openings, Finance);
      begin
         pragma Assert (Sweep.Opening_ID (Base) /= Sweep.Opening_ID (Changed_Schedule));
         pragma Assert (Sweep.Replay_ID (Base) = Sweep.Replay_ID (Changed_Schedule));
         pragma Assert (Sweep.Result_ID (Base) /= Sweep.Result_ID (Changed_Schedule));
      end;
      pragma Assert (Sweep.Definition_ID (Base) /= Sweep.Definition_ID (Changed_Finance));
      pragma Assert (Sweep.Candidate_At (Base, 1).Configuration_ID /= Sweep.Candidate_At (Changed_Finance, 1).Configuration_ID);
      pragma Assert (Sweep.Candidate_At (Base, 1).Result = Sweep.Candidate_At (Changed_Policy, 1).Result);
      pragma Assert (Sweep.Definition_ID (Base) /= Sweep.Definition_ID (Changed_Policy));
      pragma Assert (Sweep.Candidate_At (Base, 1).Configuration_ID /= Sweep.Candidate_At (Changed_Version, 1).Configuration_ID);
   end;
   declare
      function Get_Short_Experiment return Sweep.Experiment is
         Short_Input : aliased R.Snapshot;
         Short_Openings : BT.Execution_Schedule (1 .. 1);
         Reads : Natural;
      begin
         Optimization_Data.Generate (Short_Input, Short_Openings, 1, Reads);
         return Run ((Case_Of => Only_One), Source, (1, 1), Short_Input'Access, Short_Openings, Finance);
      end Get_Short_Experiment;
      E : constant Sweep.Experiment := Get_Short_Experiment;
      Metric renames Sweep.Candidate_At (E, 1).Result.Report.Metrics;
   begin
      pragma Assert (not Metric.CAGR.Available and then not Metric.Sharpe.Available and then
                     not Metric.Annualized_Volatility.Available and then not Metric.Maximum_Drawdown.Has_Loss);
   end;

   declare
      Large_Run : constant Sweep.Experiment := Run ((Case_Of => Large), Source, Limits, Input'Access, Openings, Finance);
      Values : constant Alloc.Axes := (1, 1, 2, 2, [2], [4], [2_000, 4_000], [0, 9_000], 5_000, 9_000);
      E : constant Alloc.Sweep.Experiment := Alloc.Run
        (Values, (Source.Strategy, Source.Version, Source.Policy), Limits, Input'Access, Openings, Finance);
   begin
      pragma Assert (Sweep.Count (Large_Run) = 1_024 and then Sweep.Completed (Large_Run) = 1_024);
      pragma Assert (Alloc.Sweep.Count (E) = 4 and then Alloc.Sweep.Completed (E) = 4);
      for Ordinal in 1 .. 4 loop
         declare
            Row : constant Alloc.Sweep.Candidate := Alloc.Sweep.Candidate_At (E, Ordinal);
            Strategy : Alloc.Instance;
         begin
            Alloc.Configure (Strategy, Row.Settings, Finance);
            declare
               Standalone : constant P.Result := P.Run_With_Account (Input'Access, Strategy, Openings, Finance);
            begin
               pragma Assert (Row.Result.Report = P.Summary (Standalone) and then Row.Result.Trace = Trace_Of (Standalone));
               pragma Assert (Row.Result.Report.Buys > 0 and then Row.Result.Report.Metrics.Stale_Valuations = 1);
            end;
         end;
      end loop;
      pragma Assert (Alloc.Sweep.Candidate_At (E, 1).Result.Trace /= Alloc.Sweep.Candidate_At (E, 2).Result.Trace);
      pragma Assert (Alloc.Sweep.Candidate_At (E, 1).Result.Trace /= Alloc.Sweep.Candidate_At (E, 3).Result.Trace);
   end;
   pragma Assert (Source_Reads = 2 and then Created = Finalized and then Active = 0);
   Put_Line ("qualification passed");
end Test_Optimization;