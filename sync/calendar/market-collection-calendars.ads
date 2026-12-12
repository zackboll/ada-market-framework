--  SPDX-License-Identifier: Apache-2.0

package Market.Collection.Calendars is
   Invalid_Calendar : exception;
   Max_Bytes : constant := 512 * 1_024;

   type Snapshot is record
      Calendar : Session_Calendar;
      SHA256 : String (1 .. 64) := (others => ' ');
   end record;

   --  The digest describes exactly the bytes passed to the decoder.
   function Decode (Bytes : String; Session_Limit : Positive := Max_Sessions) return Snapshot;
   --  Trusted, absolute startup path with the same policy as token files.
   function Read_Private (Path : String) return Snapshot;
end Market.Collection.Calendars;