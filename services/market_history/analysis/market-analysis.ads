--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Fixtures;
with Market.Indicators;
with Market.Storage;

package Market.Analysis is
   Max_History : constant := 16_384;
   Max_Display : constant := 1_000;
   Max_Instances : constant := 8;
   History_Limit, Display_Limit : exception;

   type Kind is (SMA, EMA, Bollinger, RSI, MACD, ATR);
   type Configuration (Method : Kind := SMA) is record
      case Method is
         when MACD => Fast, Slow, Signal : Indicators.Period_Type;
         when others =>
            Period : Indicators.Period_Type;
            case Method is
               when Bollinger => Multiplier : Indicators.Value;
               when others => null;
            end case;
      end case;
   end record;
   type Settings is array (Positive range <>) of Configuration;
   procedure Validate (Options : Settings);

   --  Columns follow configuration order. Bollinger uses middle, upper,
   --  lower, standard deviation; MACD uses line, signal, histogram.
   type Samples is array (1 .. 13) of Indicators.Sample;
   package Sample_Rows is new Ada.Containers.Vectors (Positive, Samples);
   type Snapshot is record
      First_Timestamp : Storage.Text;
      Preceding : Natural := 0;
      Full_Stored_Prefix : Boolean := True;
      Display : Fixtures.Bar_Vectors.Vector;
      Rows : Sample_Rows.Vector;
   end record;

   function Evaluate
     (Reader : Storage.Bounded_Reader'Class; Key : Storage.Series;
      Start_At, End_At : String; Options : Settings; Calculate_From : String := "") return Snapshot;
end Market.Analysis;