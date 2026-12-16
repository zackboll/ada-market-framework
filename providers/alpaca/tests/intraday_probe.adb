--  SPDX-License-Identifier: Apache-2.0
--  Offline Ada driver for the independent intraday oracle. See test_intraday.py.

with Ada.Calendar.Formatting;
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Alpaca.Collector; use Alpaca.Collector;
with Alpaca.Pages;
with Alpaca.Requests;
with Alpaca.Storage_Import;
with Alpaca.Test_Transport; use Alpaca.Test_Transport;
with Alpaca.Times;
with Market.Bars;
with Market.Fixtures;

procedure Intraday_Probe is
   use Alpaca;

   function Read (Path : String) return String is
      use Ada.Streams;
      package IO renames Stream_IO;
      File : IO.File_Type;
   begin
      IO.Open (File, IO.In_File, Path);
      declare
         Data : Stream_Element_Array (1 .. Stream_Element_Offset (IO.Size (File)));
         Last : Stream_Element_Offset;
      begin
         IO.Read (File, Data, Last);
         IO.Close (File);
         return Text : String (1 .. Integer (Last)) do
            for I in Text'Range loop
               Text (I) := Character'Val (Data (Stream_Element_Offset (I)));
            end loop;
         end return;
      end;
   end Read;

   function Base_Query (Config : Requests.Request) return String is
     (Requests.Query (Config, ""));

   procedure Collect_Fixture (Config : Requests.Request; Decode_Only : Boolean) is
      Mode : constant String := Argument (5);
      Watch : aliased Fake_Clock;
      Steps : aliased Script := (1 .. Argument_Count - 5 => (At_Seconds => 0.0, others => <>));
      Client : Fake_HTTP (Watch'Access, Steps'Access, null);

      procedure Fault (Path : String) is
         Leaf : constant String := Ada.Directories.Simple_Name (Path);
      begin
         if Mode = "write" and then Leaf = "manifest.json" then
            --  Force Stream_IO.Create to fail on the occupied path.
            Ada.Directories.Create_Directory (Path);
         elsif Mode = "publish" and then Leaf = "manifest.json" then
            --  Preserve an existing destination at the atomic rename step.
            declare
               Stage : constant String := Ada.Directories.Containing_Directory (Path);
            begin
               Ada.Directories.Create_Directory
                 (Ada.Directories.Containing_Directory (Stage) & "/run-" & Stage (Stage'Last - 5 .. Stage'Last));
            end;
         end if;
      end Fault;
   begin
      for I in Steps'Range loop
         declare
            --  Fixture paths encode the expected preceding token. The
            --  first page (or a retry of it) has the stem "first".
            Name : constant String := Ada.Directories.Base_Name (Argument (I + 5));
         begin
            Steps (I) :=
              (Reply => (Result => Received, Status => (if Mode = "retry" then 503 else 200),
                         Content => To_Unbounded_String (Read (Argument (I + 5))), others => <>),
               Token => To_Unbounded_String (if Name = "first" then "" else "&page_token=" & Name),
               At_Seconds => (if Mode = "retry" then Duration (I - 1) else 0.0),
               Elapsed => (if Mode = "elapsed" then 1.0 else 0.0));
         end;
      end loop;
      if Decode_Only then
         declare
            Rows : Pages.Symbol_Bars.Map;
            Token : Unbounded_String;
            Currency : Boolean;
            Count : Natural := 0;
            Start : constant Time := Ada.Real_Time.Clock;
         begin
            for Symbol of Requests.Symbols (Config) loop
               Rows.Insert (Symbol, Market.Fixtures.Bar_Vectors.Empty_Vector);
            end loop;
            for Item of Steps loop
               Pages.Decode (To_String (Item.Reply.Content), Config, Rows, Count, Token, Currency);
            end loop;
            Put_Line (Image (Count) & Duration'Image (To_Duration (Ada.Real_Time.Clock - Start)));
         end;
         return;
      end if;
      declare
         use type Ada.Calendar.Time;
         Wall_Text : constant String := Argument (3);
      begin
         Watch.Wall_Start := Ada.Calendar.Formatting.Value (Wall_Text (1 .. 19), Time_Zone => 0) +
           (if Wall_Text'Length > 19 then Duration'Value ("0" & Wall_Text (20 .. Wall_Text'Last)) else 0.0);
      end;
      Client.Base_Query := To_Unbounded_String (Base_Query (Config));
      declare
         Run : constant Completed_Run := Collect (Config, Argument (4), Client, Watch, Fault'Access,
                                                 Allow_Empty => Mode = "empty");
      begin
         pragma Assert (not (Client.Bad_Query or Client.Bad_Time or Client.Extra_Call));
         pragma Assert (Client.Calls = Steps'Length);
         Put_Line (To_String (Run.Directory));
      end;
   exception
      when Alpaca.Error =>
         pragma Assert (not (Client.Bad_Query or Client.Bad_Time or Client.Extra_Call));
         Put_Line ("calls=" & Image (Client.Calls));
         raise;
   end Collect_Fixture;

   --  One independent single-row SYNTHA page per line. Report the open
   --  coefficient directly from fixed point, without CSV formatting or
   --  another decimal conversion. Unexpected exceptions fail the batch.
   procedure Batch (Config : Requests.Request) is
   begin
      while not End_Of_File loop
         declare
            Text : constant String := Get_Line;
            Rows : Pages.Symbol_Bars.Map;
            Token : Unbounded_String;
            Currency : Boolean;
            Count : Natural := 0;
         begin
            Rows.Insert ("SYNTHA", Market.Fixtures.Bar_Vectors.Empty_Vector);
            Pages.Decode (Text, Config, Rows, Count, Token, Currency);
            pragma Assert (Count = 1);
            Put_Line (Long_Long_Integer'Image (Long_Long_Integer'Integer_Value
              (Market.Bars.Open_Price (Rows ("SYNTHA").First_Element))));
         exception
            when E : Alpaca.Error =>
               Put_Line ("reject: " & Ada.Exceptions.Exception_Message (E));
         end;
      end loop;
   end Batch;

   procedure Verify (Directory : String) is
      procedure Visit (Config : Requests.Request; Rows : Market.Fixtures.Bar_Vectors.Vector) is
      begin
         Put_Line (Requests.Timeframe_Image (Requests.Timeframe (Config)) & ' ' & Image (Natural (Rows.Length)));
      end Visit;
   begin
      Storage_Import.Verify_Run (Directory, Visit'Access);
   end Verify;

begin
   case Argument (1) (1) is
      when 'b' => Batch (Requests.Load (Argument (2)));
      when 't' =>
         declare
            T : constant Times.Timestamp := Requests.Normalize_Label (Requests.One_Minute, Argument (2));
         begin
            Put_Line (T & ' ' & Times.Minute_End (T));
         end;
      when 'p' =>
         declare
            Config : constant Requests.Request := Requests.Load (Argument (2));
            Profile : constant Requests.Bar_Timeframe := Requests.Timeframe (Config);
         begin
            Put_Line (Image (Requests.Schema_Version (Profile)) & ' ' & Requests.Timeframe_Image (Profile));
            Put_Line (Base_Query (Config));
         end;
      when 'c' | 'd' => Collect_Fixture (Requests.Load (Argument (2)), Argument (1) = "decode");
      when 'v' => Verify (Argument (2));
      when others => raise Program_Error with "unknown probe mode";
   end case;
exception
   when E : Alpaca.Error | Storage_Import.Invalid_Dataset =>
      Put_Line (Standard_Error, Ada.Exceptions.Exception_Message (E));
      Set_Exit_Status (Failure);
end Intraday_Probe;
