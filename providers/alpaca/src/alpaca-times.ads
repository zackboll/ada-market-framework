--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;

package Alpaca.Times is
   subtype Timestamp is String (1 .. 20);
   function Normalize (Text : String) return Timestamp;
   function UTC_Image (Value : Ada.Calendar.Time) return Timestamp;

   --  Return the greater valid hint's wait (or zero). Invalid hints are
   --  ignored; distant valid hints saturate above any supported run budget.
   function Retry_Wait
     (Retry_After, Rate_Reset : String; Now : Ada.Calendar.Time) return Duration;
end Alpaca.Times;