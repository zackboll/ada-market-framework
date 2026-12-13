--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Backtest;
with Market.Optimization;
with Market.Replay;
with Optimization_Allocation;
with Optimization_Data;

procedure Benchmark_Optimization is
   package Demo renames Optimization_Allocation;
   package Sweep renames Demo.Sweep;
   package R renames Market.Replay;
   package O renames Market.Optimization;
   Mode : constant String := Ada.Command_Line.Argument (1);
   Workers : constant Natural := (if Ada.Command_Line.Argument_Count = 1 then 0
                                  else Positive'Value (Ada.Command_Line.Argument (2)));
   Policy : constant O.Execution_Policy := (if Workers = 0 then O.Sequential else O.Parallel (Workers));
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("synthetic-account-sma"), To_Unbounded_String ("1"), To_Unbounded_String ("fast<slow-v1"));

   procedure Print_Peak_RSS is
      Status : File_Type;
   begin
      --  Read this executable's Linux high-water mark after exec, not the
      --  Python launcher's or a cumulative child-process high-water mark.
      Open (Status, In_File, "/proc/self/status");
      while not End_Of_File (Status) loop
         declare
            Line : constant String := Get_Line (Status);
         begin
            if Line'Length >= 6 and then Line (1 .. 6) = "VmHWM:" then
               Put_Line ("peak_rss=" & Line (7 .. Line'Last));
               Close (Status);
               return;
            end if;
         end;
      end loop;
      Close (Status);
      raise Program_Error with "Linux process peak RSS unavailable";
   end Print_Peak_RSS;

   procedure Benchmark (Series, Sessions, Count : Positive; Values : Demo.Axes) is
      Input : aliased R.Snapshot;
      Openings : Market.Backtest.Execution_Schedule (1 .. Sessions);
      Reads : Natural;
      Before_Admission : constant Time := Clock;
   begin
      Optimization_Data.Generate (Input, Openings, Series, Reads);
      declare
         Before_Run : constant Time := Clock;
         Item : constant Sweep.Experiment := Demo.Run
           (Values, Source, (Count, Count * Series * Sessions), Input'Access, Openings, Optimization_Data.Finance,
             Measure => True, Execution => Policy);
         Elapsed : constant Duration := To_Duration (Clock - Before_Run);
         Times : constant Sweep.Timings := Sweep.Profile (Item);
         Wall : constant Sweep.Wall_Timings := Sweep.Execution_Statistics (Item);
      begin
         pragma Assert (Sweep.Completed (Item) = Count and then Reads = Series);
         pragma Assert (Sweep.Candidate_At (Item, Count).Result.Report.Buys > 0);
         Put_Line ("slots=" & Series'Image & " releases=" & Sessions'Image & " candidates=" & Count'Image &
                   " replay_admission_s=" & To_Duration (Before_Run - Before_Admission)'Image &
                   " experiment_s=" & Elapsed'Image & " candidates_per_s=" & Float'Image (Float (Count) / Float (Elapsed)));
         Put_Line ("requested_workers=" & Workers'Image & " effective_workers=" & Wall.Effective_Workers'Image &
                   " wall_s=" & Wall.Total'Image & " preflight_s=" & Wall.Preflight'Image &
                   " startup_s=" & Wall.Worker_Startup'Image & " shutdown_s=" & Wall.Worker_Shutdown'Image);
         Put_Line ("simulation_s=" & Times.Simulation'Image & " mean_backtest_s=" & Duration'Image (Times.Simulation / Count) &
                   " trace_encode_and_hash_s=" & Times.Trace_Hashing'Image & " summary_s=" & Times.Summary'Image &
                   " summary_bytes=" & Sweep.Summary_Bytes (Item)'Image);
         Put_Line ("identity=" & Sweep.Result_ID (Item));
         Print_Peak_RSS;
      end;
   end Benchmark;
begin
   if Mode = "192" then
      Benchmark (4, 96, 192, (4, 4, 4, 3, [2, 3, 4, 5], [6, 8, 10, 12],
                              [500, 1_000, 2_000, 2_500], [0, 1_000, 2_000], 3_000, 8_000));
   elsif Mode = "1024" then
      Benchmark (4, 96, 1_024, (4, 4, 8, 8, [2, 3, 4, 5], [6, 8, 10, 12],
                 [250, 500, 750, 1_000, 1_500, 2_000, 2_250, 2_500],
                 [0, 500, 1_000, 1_500, 2_000, 2_500, 3_000, 3_500], 3_000, 8_000));
   elsif Mode = "max-replay" then
      Benchmark (R.Max_Series, R.Max_Sessions, 2,
                 (1, 1, 2, 1, [2], [8], [250, 500], [1_000], 1_000, 8_000));
   elsif Mode = "4096" then
      Benchmark (4, 96, 4_096, (4, 4, 16, 16, [2, 3, 4, 5], [6, 8, 10, 12],
                               [for I in 1 .. 16 => I * 150], [for I in 1 .. 16 => (I - 1) * 250], 3_000, 8_000));
   elsif Mode = "max-replay-8" then
      Benchmark (R.Max_Series, R.Max_Sessions, 8,
                 (1, 1, 8, 1, [2], [8], [for I in 1 .. 8 => I * 100], [1_000], 1_000, 8_000));
   else
      raise Program_Error with "use 192, 1024, 4096, max-replay or max-replay-8";
   end if;
end Benchmark_Optimization;