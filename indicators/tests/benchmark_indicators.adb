--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with Ada.Text_IO;
with Market.Fixtures;
with Indicator_Fixtures;
with System;

procedure Benchmark_Indicators is
   use Ada.Real_Time, Ada.Text_IO, Indicator_Fixtures;
   use type I.Value;
   use type B.Price;

   type Workload is (SMA_Only, EMA_Only, RSI_Only, MACD_Only, Bands_Only, ATR_Only, All_Six);
   Observations : constant := 100_000;
   Repeats : constant := 3;
   Bars : Market.Fixtures.Bar_Vectors.Vector;
   package Seconds_IO is new Ada.Text_IO.Fixed_IO (Duration);
   package Rate_IO is new Ada.Text_IO.Float_IO (Long_Float);
   pragma Assert (System.Storage_Unit = 8);

   procedure Measure (Mode : Workload; Config : Configuration) is
      Self : Suite;
      Started : Time;
      type Timings is array (1 .. Repeats) of Duration;
      Elapsed : Timings;
      Middle : Duration;
      X : Snapshot;
      Checksum : I.Value;
      --  Print the inline object and the exact-sized ring payload separately.
      Inline : constant Natural :=
        (case Mode is
            when SMA_Only => Self.S'Size / 8, when EMA_Only => Self.E'Size / 8,
            when RSI_Only => Self.R'Size / 8, when MACD_Only => Self.M'Size / 8,
            when Bands_Only => Self.W'Size / 8, when ATR_Only => Self.A'Size / 8,
            when All_Six => Self'Size / 8);
      --  The ring specifies 64-bit storage per exact price coefficient.
      Ring : constant Natural := 8 *
        (case Mode is
            when SMA_Only => Config.SMA_N, when Bands_Only => Config.Bands_N,
            when All_Six => Config.SMA_N + Config.Bands_N, when others => 0);
   begin
      --  Allocate only the state being measured (both rings for All_Six).
      case Mode is
         when SMA_Only => SMA.Initialize (Self.S, Config.SMA_N);
         when EMA_Only => EMA.Initialize (Self.E, Config.EMA_N);
         when RSI_Only => RSI.Initialize (Self.R, Config.RSI_N);
         when MACD_Only => MACD.Initialize (Self.M, Config.Fast_N, Config.Slow_N, Config.Signal_N);
         when Bands_Only => Bands.Initialize (Self.W, Config.Bands_N, 2.0);
         when ATR_Only => ATR.Initialize (Self.A, Config.ATR_N);
         when All_Six => Initialize (Self, Config);
      end case;
      for Run in Elapsed'Range loop
         --  Only initialized state can be reset. Exclude resets, fixture
         --  construction and result retrieval from timed regions.
         case Mode is
            when SMA_Only => SMA.Reset (Self.S);
            when EMA_Only => EMA.Reset (Self.E);
            when RSI_Only => RSI.Reset (Self.R);
            when MACD_Only => MACD.Reset (Self.M);
            when Bands_Only => Bands.Reset (Self.W);
            when ATR_Only => ATR.Reset (Self.A);
            when All_Six => Reset (Self);
         end case;
         Started := Clock;
         for Item of Bars loop
            case Mode is
               when SMA_Only => SMA.Update (Self.S, Item);
               when EMA_Only => EMA.Update (Self.E, Item);
               when RSI_Only => RSI.Update (Self.R, Item);
               when MACD_Only => MACD.Update (Self.M, Item);
               when Bands_Only => Bands.Update (Self.W, Item);
               when ATR_Only => ATR.Update (Self.A, Item);
               when All_Six => Update (Self, Item);
            end case;
         end loop;
         Elapsed (Run) := To_Duration (Clock - Started);
      end loop;
      Middle := Duration'Max (Duration'Min (Elapsed (1), Elapsed (2)),
                              Duration'Min (Duration'Max (Elapsed (1), Elapsed (2)), Elapsed (3)));
      X := Current (Self);
      Checksum := (case Mode is
         when SMA_Only => X.S.Amount, when EMA_Only => X.E.Amount, when RSI_Only => X.R.Amount,
         when MACD_Only => X.M.Histogram.Amount, when Bands_Only => X.W.Upper,
         when ATR_Only => X.A.Amount, when All_Six => X.S.Amount + X.E.Amount + X.R.Amount
           + X.M.Histogram.Amount + X.W.Upper + X.A.Amount);
      Put (Mode'Image & " inline=" & Inline'Image & " ring=" & Ring'Image & " seconds=");
      Seconds_IO.Put (Middle, Fore => 1, Aft => 6);
      Put (" bars/sec=");
      Rate_IO.Put (Long_Float (Observations) / Long_Float (Middle), Fore => 1, Aft => 0, Exp => 0);
      Put_Line (" checksum=" & Checksum'Image);
   end Measure;
begin
   for J in 1 .. Observations loop
      Bars.Append (Observation (J, 100.0 + B.Price (J mod 5_001) / 137, Spread => 0.125));
   end loop;
   Put_Line ("Median of 3 x 100,000 sequential observations per workload, mantissa=" &
             I.Value'Machine_Mantissa'Image & " value bits=" & I.Value'Object_Size'Image);
   Put_Line ("representative: SMA/EMA/RSI/MACD/Bands/ATR=20/20/14/12,26,9/20/14");
   for Mode in Workload loop
      Measure (Mode, Representative);
   end loop;
   Put_Line ("maximum: 4096 for all periods except MACD fast=4095");
   for Mode in Workload loop
      Measure (Mode, Maximum);
   end loop;
end Benchmark_Indicators;