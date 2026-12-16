--  SPDX-License-Identifier: Apache-2.0

--  Offline example_minute_plan DATABASE; supply a new private database.
--  See docs/incremental-collection.md. Exit 0 on success; errors propagate.

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Fixtures;
with Market.Storage.SQLite;

procedure Example_Minute_Plan is
   DB : Market.Storage.SQLite.Connection;
   Day : constant String := "2024-01-02";
   Targets : Market.Collection.Series_Lists.Vector;
   Intervals : Market.Collection.Intraday.Interval_Lists.Vector;
   Rows : Market.Fixtures.Bar_Vectors.Vector;
   Metadata : constant Market.Storage.Dataset_Metadata :=
     (Market.Bars.Synthetic, To_Unbounded_String ("invented"), To_Unbounded_String ("example"),
      To_Unbounded_String ("example"), 1, To_Unbounded_String (Day & "T15:00:00Z"),
      To_Unbounded_String (Day & "T15:00:00Z"), 1, 1, To_Unbounded_String ("synthetic example"));
begin
   Targets.Append (Market.Storage.Series'
     (Market.Bars.Synthetic, To_Unbounded_String ("SYNTHA"), Market.Bars.Synthetic_Feed, Market.Bars.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Day)));
   Intervals.Append (Market.Collection.Intraday.Interval'
     (Day, Day & "T14:30:00Z", Day & "T14:40:00Z"));
   DB.Open (Ada.Command_Line.Argument (1), Market.Storage.Initialize);
   Rows.Append (Market.Bars.Create ("SYNTHA", Day & "T14:31:00Z", 1.0, 1.0, 1.0, 1.0, 10.0,
                                   Market.Bars.Synthetic, Market.Bars.Synthetic_Feed, Market.Bars.Raw));
   declare
      Seed : constant Market.Storage.Import_Result := DB.Import_Dataset
        (Metadata, Market.Bars.Synthetic_Feed, Market.Bars.Raw, "1Min", "USD", Day, Rows);
      Calendar : constant Market.Collection.Intraday.Schedule :=
        Market.Collection.Intraday.Create ("example", "America/New_York", Day, Day, Intervals);
      Plan : constant Market.Collection.Intraday.Minute_Plan := Market.Collection.Intraday.Build
        (DB, Calendar, Targets, Day, Day, Day & "T14:39:00Z", Lag => 120, Limits => (others => <>));
   begin
      Ada.Text_IO.Put_Line ("seeded" & Seed.New_Bars'Image & " existing" & Plan.Totals.Existing'Image &
                            " missing" & Plan.Totals.Missing'Image & " deferred" & Plan.Totals.Deferred'Image);
      for Item of Plan.Windows loop
         Ada.Text_IO.Put_Line (Item.First & " through " & Item.Last);
      end loop;
   end;
   DB.Close;
end Example_Minute_Plan;
