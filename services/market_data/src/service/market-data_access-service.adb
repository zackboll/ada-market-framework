--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Alpaca.Requests;
with GNAT.Sockets; use GNAT.Sockets;
with Market.Data_Access.Files;
with Market.Data_Access.Native;
with Market.Data_Access.Policy;
with Market.Data_Access.Protocol; use Market.Data_Access.Protocol;
with Market.Data_Access.Rate;
with Market.Data_Access.Wire;
with Market.Filesystem.Paths;
with Market.Filesystem.Privacy;

package body Market.Data_Access.Service is
   --  Design: one task and one worker process. `Run` polls the listener
   --  every 25 ms and reaps the worker without blocking in between, so
   --  status requests and `busy` refusals are answered while a worker
   --  runs. The connection that started the work (`Owner`) stays open until
   --  the worker ends and receives the only reply. The worker writes only
   --  into the private staging directory; the service alone publishes a
   --  collected run into the archives, after its own checks. Because at
   --  most one worker exists, the rate ledger has a single writer.
   package C renames Native.C;
   package D renames Ada.Directories;
   package Privacy renames Market.Filesystem.Privacy;
   package Paths renames Market.Filesystem.Paths;
   use type C.int;

   procedure Run (Config_Path : String) is
      Config : constant Policy.Configuration := Policy.Load (Config_Path);
      Path : constant String := To_String (Config.Socket);
      State : constant String := To_String (Config.State);
      Archives : constant String := Policy.Archives (Config);
      Stage : constant String := Policy.Work (Config);
      Socket_Lock, State_Lock : C.int := -1;
      Child : Native.PID := -1;
      Listener, Peer, Owner : Socket_Type := No_Socket;
      Bound : Boolean := False;
      Deadline : Time;
      Serial, Active_ID : Natural := 0;
      Active_Op : Operation := Status;

      procedure Discard_Stage is
      begin
         if D.Exists (Stage) then
            Privacy.Require_Private_Directory (Stage);
            D.Delete_Tree (Stage);
         end if;
      end Discard_Stage;

      procedure Cleanup is
         Ignored : C.int;
      begin
         if Child > 0 then
            Ignored := Native.Reap (Child, 1);
            Child := -1;
         end if;
         if State_Lock >= 0 then
            begin
               Discard_Stage;
            exception
               when others => null;
            end;
         end if;
         Wire.Close (Owner);
         Wire.Close (Peer);
         Wire.Close (Listener);
         if Bound then
            Ignored := Native.Unlink_Socket (C.To_C (Path));
         end if;
         if Socket_Lock >= 0 then
            Ignored := Native.Close (Socket_Lock);
         end if;
         if State_Lock >= 0 then
            Ignored := Native.Close (State_Lock);
         end if;
      end Cleanup;

      procedure Send (Socket : Socket_Type; ID : Natural; Content : String) is
      begin
         Wire.Send (Socket, "{""v"":1,""request_id"":" & Image (ID) & "," &
                    Content (Content'First + 1 .. Content'Last), Clock + Milliseconds (250));
      exception
         when Socket_Error | Wire.Disconnected | Wire.IO_Timeout => null;
      end Send;

      procedure Fail (Socket : Socket_Type; ID : Natural; Category : String) is
      begin
         Send (Socket, ID, "{""ok"":false,""disposition"":""failed"",""category"":" & Quote (Category) & "}");
      end Fail;

      --  Reaps a finished worker (killing it once the deadline passed) and
      --  replies to its owner. The worker leaves `<stage>/reply`: the run ID
      --  or `-` on the first line, then its JSON reply. A collected run is
      --  published by a no-replace rename only if the archives still fit
      --  their byte budget with the run included, the deadline has not
      --  passed and the service is not stopping; otherwise the client gets
      --  a failure and the staged run is discarded. During shutdown no
      --  reply is sent. The staging directory is always removed.
      procedure Complete is
         Result : C.int;
         Expired : Boolean;
      begin
         if Child <= 0 then
            return;
         end if;
         Expired := Clock >= Deadline;
         Result := Native.Reap (Child, (if Expired then 1 else 0));
         if Result = 0 then
            return;
         end if;
         if Result < 0 then
            raise Program_Error;
         end if;
         Child := -1;
         if Native.Stopping = 0 then
            if Expired or else Clock >= Deadline then
               Fail (Owner, Active_ID, "deadline");
            elsif Result /= 1 then
               Fail (Owner, Active_ID, "worker_failed");
            else
               begin
                  declare
                     Text : constant String := Files.Read (Stage & "/reply", Max_Response - 64);
                     LF : constant Natural := Ada.Strings.Fixed.Index (Text, (1 => ASCII.LF));
                     ID : constant String := Text (1 .. LF - 1);
                     JSON : constant String := Text (LF + 1 .. Text'Last);
                  begin
                     if LF = 0 or else JSON'Length < 2 or else JSON (JSON'First) /= '{' then
                        raise Invalid_Message;
                     end if;
                     if ID /= "-" then
                        if Active_Op /= Collect or else not Valid_Run_ID (ID) then
                           raise Invalid_Message;
                        end if;
                        declare
                           Name : constant String := "/run-" & ID;
                           Capacity : constant C.int := Native.Capacity
                             (C.To_C (Archives), C.int (Config.Caps.Archive_Bytes), 0);
                        begin
                           if Capacity < 0 then
                              raise Invalid_Message;
                           elsif Capacity = 0 then
                              Fail (Owner, Active_ID, "archive_capacity");
                           elsif Clock >= Deadline then
                              Fail (Owner, Active_ID, "deadline");
                           elsif Native.Stopping = 0 then
                              Privacy.Require_Private_Directory (Stage & Name);
                              Privacy.Rename_No_Replace (Stage & Name, Archives & Name);
                              Send (Owner, Active_ID, JSON);
                           end if;
                        end;
                     else
                        Send (Owner, Active_ID, JSON);
                     end if;
                  end;
               exception
                  when others => Fail (Owner, Active_ID, "archive_or_worker_failed");
               end;
            end if;
         end if;
         Wire.Close (Owner);
         Discard_Stage;
      end Complete;

      --  Handles one connection. Status is answered at any time, and a
      --  disabled export is refused even while a worker runs. A collection
      --  must pass the rate pre-check (the
      --  worker itself records attempts in the ledger) and reserve its
      --  worst-case archive space (`Policy.Collection_Reserve`) before a
      --  worker is started. The worker receives its request through
      --  `<stage>/input`, never on its command line.
      procedure Admit is
         Item : Request;
         Input : Unbounded_String;
      begin
         Serial := (if Serial = Natural'Last then 1 else Serial + 1);
         Wire.Prepare (Peer);
         Item := Decode (Wire.Receive (Peer, Max_Request, Clock + Seconds (1)));
         if Native.Stopping /= 0 then
            return;
         end if;
         if Item.Op = Status then
            Send (Peer, Serial, "{""ok"":true,""disposition"":""ready"",""busy"":" &
                  (if Child > 0 then "true" else "false") & ",""export_enabled"":" &
                  (if Config.Export_Enabled then "true" else "false") & "}");
            return;
          elsif Item.Op in Export | Export_Dataset and then not Config.Export_Enabled then
            Fail (Peer, Serial, "export_disabled");
            return;
         elsif Child > 0 then
            Fail (Peer, Serial, "busy");
            return;
         end if;

         if Item.Op = Collect then
            declare
               Request : constant Alpaca.Requests.Request := Policy.Provider_Request (Item, Config.Caps);
               Capacity : C.int;
            begin
               Input := To_Unbounded_String ('C' & Alpaca.Requests.Provenance (Request));
               begin
                  if not Rate.Available (State, Config.Caps.Per_Minute) then
                     raise Rate.Limited_Rate;
                  end if;
               exception
                  when Rate.Limited_Rate =>
                     Fail (Peer, Serial, "rate_limited");
                     return;
                  when others =>
                     Fail (Peer, Serial, "rate_unavailable");
                     return;
               end;
               Capacity := Native.Capacity (C.To_C (Archives), C.int (Config.Caps.Archive_Bytes),
                                            C.int (Policy.Collection_Reserve (Config.Caps)));
               if Capacity /= 1 then
                  Fail (Peer, Serial, (if Capacity = 0 then "archive_capacity" else "archive_unavailable"));
                  return;
               end if;
            end;
         else
             Input := To_Unbounded_String ((if Item.Op = Export then 'E' else 'D') & To_String (Item.Run_ID));
         end if;

         Privacy.Create_Private_Directory (Stage);
         Files.Write (Stage & "/input", To_String (Input));
         Deadline := Clock + Seconds (Config.Caps.Collection_Seconds);
         Child := Native.Spawn (C.To_C (Config_Path));
         if Child < 1 then
            Discard_Stage;
            Fail (Peer, Serial, "worker_unavailable");
            return;
         end if;
         Owner := Peer;
         Peer := No_Socket;
         Active_ID := Serial;
         Active_Op := Item.Op;
      exception
         when Invalid_Message => Fail (Peer, Serial, "invalid_request");
         when Wire.IO_Timeout => Fail (Peer, Serial, "request_timeout");
         when Wire.Disconnected | Socket_Error => null;
      end Admit;

      --  Startup order matters: the state lock makes this the only service
      --  for the state directory, and stale staging is removed only while
      --  holding it. Workers inherit that lock, so a new service cannot
      --  start while a worker of an earlier one still runs, which keeps the
      --  rate ledger single-writer. The socket lock is taken before a stale
      --  socket is unlinked, so a running service's socket is never
      --  removed. The credential check (`--check` worker, 3 s) runs before
      --  the socket exists, so clients never reach a service that cannot
      --  collect.
      procedure Start is
         Dir : constant String := Paths.Outside_Git_Directory (State, Additional_Bytes => 96);
         Runtime : constant String := D.Containing_Directory (Path);
         Credential_Deadline : Time;
         Result : C.int;
      begin
         if Dir /= State or else Paths.Outside_Git_Directory (Runtime) /= Runtime then
            raise Invalid_Message;
         end if;
         Privacy.Require_Private_Directory (State);
         State_Lock := Native.Lock (C.To_C (State & "/service.lock"), 1);
         if State_Lock < 0 then
            raise Invalid_Message;
         end if;
         if Paths.Outside_Git_Directory (Archives, Create => True) /= Archives then
            raise Invalid_Message;
         end if;
         Privacy.Require_Private_Directory (Archives);
         Discard_Stage;

         Socket_Lock := Native.Lock (C.To_C (Path & ".lock"), 0);
         if Socket_Lock < 0 then
            raise Invalid_Message;
         end if;
         Child := Native.Spawn (C.To_C (Config_Path), Check => 1);
         if Child < 1 then
            raise Invalid_Message;
         end if;
         Credential_Deadline := Clock + Seconds (3);
         loop
            if Clock >= Credential_Deadline or else Native.Stopping /= 0 then
               raise Invalid_Message;
            end if;
            Result := Native.Reap (Child, 0);
            exit when Result /= 0;
            delay 0.02;
         end loop;
         Child := -1;
         if Result /= 1 or else Native.Unlink_Socket (C.To_C (Path)) /= 1 then
            raise Invalid_Message;
         end if;
         Create_Socket (Listener, Family_Unix, Socket_Stream);
         Wire.Prepare (Listener);
         Bind_Socket (Listener, Unix_Socket_Address (Path));
         Bound := True;
         if Native.Socket_Mode (C.To_C (Path)) /= 1 then
            raise Invalid_Message;
         end if;
         Listen_Socket (Listener, 8);
      end Start;
   begin
      Start;
      while Native.Stopping = 0 loop
         Complete;
         declare
            Addr : Sock_Addr_Type;
            Read_Set, Write_Set : Socket_Set_Type;
            Status : Selector_Status;
         begin
            Set (Read_Set, Listener);
            Check_Selector (Null_Selector, Read_Set, Write_Set, Status, 0.025);
            if Is_Set (Read_Set, Listener) and then Native.Stopping = 0 then
               Accept_Socket (Listener, Peer, Addr);
               Admit;
               Wire.Close (Peer);
            end if;
         exception
            when E : Socket_Error =>
               Wire.Close (Peer);
               if Native.Stopping = 0 and then Resolve_Exception (E) not in
                 Interrupted_System_Call | Resource_Temporarily_Unavailable | Software_Caused_Connection_Abort
               then
                  raise;
               end if;
         end;
      end loop;
      Cleanup;
   exception
      when others =>
         Cleanup;
         raise;
   end Run;
end Market.Data_Access.Service;