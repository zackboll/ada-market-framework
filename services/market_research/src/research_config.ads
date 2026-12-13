--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Market.Backtest.Portfolios;
with Market.Collection;
with Market.Reference.Buy_Hold;
with Market.Reference.Dual_SMA;
with Market.Reference.RSI;
with Market.Replay;

package Research_Config is
   --  Private application grammar and fully explicit research settings.

   package U renames Ada.Strings.Unbounded;
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package R renames Market.Replay;

   Invalid_Config, Invalid_Schedule : exception;
   type Strategy_Kind is (Cash, Buy_Hold, Dual_SMA, RSI);
   function Name (Kind : Strategy_Kind) return String;

   type Rule (Kind : Strategy_Kind := Cash) is record
      case Kind is
         when Cash => null;
         when Buy_Hold => Buy : Market.Reference.Buy_Hold.Parameters;
         when Dual_SMA => SMA : Market.Reference.Dual_SMA.Parameters;
         when RSI => RSI_Settings : Market.Reference.RSI.Parameters;
      end case;
   end record;

   type Configuration (Series, Sessions : Natural) is record
      Database, Calendar_Path : U.Unbounded_String;
      Scope : R.Scope;
      Keys : R.Series_List (1 .. Series);
      Schedule : BT.Execution_Schedule (1 .. Sessions);
      Strategy : Rule;
      Finance : P.Configuration;
   end record;

   --  Reads an owner-only file outside Git, bounded to 512 KiB.
   function Read_Private (Path : String) return Configuration;

   --  Decode a bounded browser selection, using one-based startup series IDs.
   --  Copy only approved keys and openings; the paths and cutoff stay fixed.
   function Select_Scope (Approved : Configuration; JSON : String) return Configuration;

   --  Checks calendar coverage, cutoff and all scoped openings before SQLite capture.
   procedure Validate_Schedule
     (Scope : R.Scope; Calendar : Market.Collection.Session_Calendar;
      Schedule : BT.Execution_Schedule);
end Research_Config;