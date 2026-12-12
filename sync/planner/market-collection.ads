--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Storage;

package Market.Collection is
   Invalid_Input, Limit_Exceeded : exception;

   Max_Sessions : constant := 4_096;
   Max_Series   : constant := 100;
   Max_Windows  : constant := 1_000;
   Max_Query_Rows : constant := 16_384;

   subtype Date is String (1 .. 10);
   subtype Timestamp is String (1 .. 20);
   type Session is record
      Day : Date;
      Label_UTC, Eligible_UTC : Timestamp;
   end record;
   package Session_Lists is new Ada.Containers.Vectors (Positive, Session);

   type Session_Calendar is private;
   --  v1 labels use the session's date in UTC. The timezone is schedule
   --  metadata, not an offset rule. No dates are inferred from it.
   function Create_Calendar
     (Identity, Timezone : String; From_Date, Through_Date : Date;
      Sessions : Session_Lists.Vector; Session_Limit : Positive) return Session_Calendar;
   function Identity (Calendar : Session_Calendar) return String;
   function Timezone (Calendar : Session_Calendar) return String;
   function First_Date (Calendar : Session_Calendar) return Date;
   function Last_Date (Calendar : Session_Calendar) return Date;
   function Session_Count (Calendar : Session_Calendar) return Natural;
   function Session_At (Calendar : Session_Calendar; Index : Positive) return Session;
   --  Digest of admitted decoder bytes; empty for a programmatically created calendar.
   function Exact_Byte_Digest (Calendar : Session_Calendar) return String;

   package Series_Lists is new Ada.Containers.Vectors
     (Positive, Storage.Series, Storage."=");
   type Bounds is record
      Series_Limit, Window_Limit, Sessions_Per_Window : Positive;
   end record;
   type Window is record
      Key : Storage.Series;
      First, Last : Positive; --  Inclusive indices into the supplied calendar.
   end record;
   package Window_Lists is new Ada.Containers.Vectors (Positive, Window);

   type Coverage is record
      Expected, Existing, Missing, Deferred : Natural := 0;
   end record;
   type Series_Coverage is record
      Key : Storage.Series;
      Counts : Coverage;
      Windows : Natural := 0;
   end record;
   package Coverage_Lists is new Ada.Containers.Vectors (Positive, Series_Coverage);
   type Plan is record
      Totals : Coverage;
      By_Series : Coverage_Lists.Vector;
      Windows : Window_Lists.Vector;
   end record;

   --  One injected UTC snapshot for the whole plan. Expected counts eligible
   --  observations only; Deferred is counted separately, even if stored.
   --  Windows sort by symbol, then the remaining key fields, then session.
   --  Checkpoint, if supplied, may cancel bounded work by raising; it must
   --  not access DB (it can run inside a Query callback).
   function Build
     (DB : Storage.Database'Class; Calendar : Session_Calendar; Targets : Series_Lists.Vector;
      From_Date, Through_Date : Date; Now_UTC : Timestamp; Limits : Bounds;
      Checkpoint : access procedure := null; Days_Per_Window : Positive := Positive'Last) return Plan;

   function Includes
     (Calendar : Session_Calendar; Item : Window; Label_UTC : Timestamp) return Boolean;
   function Includes
     (Calendar : Session_Calendar; Item : Window; Label_UTC, Now_UTC : Timestamp) return Boolean;
   function Count_Missing
     (DB : Storage.Database'Class; Calendar : Session_Calendar; Item : Window;
      Checkpoint : access procedure := null) return Natural;

private
   type Session_Calendar is record
      ID, Zone : Storage.Text;
      First, Last : Date := (others => ' ');
      Sessions : Session_Lists.Vector;
      Byte_Digest : String (1 .. 64) := (others => ' ');
   end record;
end Market.Collection;