--  SPDX-License-Identifier: Apache-2.0

with Ada.Streams; use Ada.Streams;
with Interfaces; use Interfaces;

package body Market.Data_Access.Wire is
   use GNAT.Sockets;
   use Ada.Real_Time;

   procedure Prepare (Socket : Socket_Type) is
      Request : Request_Type := (Non_Blocking_IO, True);
      OK : Boolean;
   begin
      Set_Close_On_Exec (Socket, True, OK);
      if not OK then
         raise Disconnected;
      end if;
      Control_Socket (Socket, Request);
   end Prepare;

   procedure Close (Socket : in out Socket_Type) is
      Previous : constant Socket_Type := Socket;
   begin
      Socket := No_Socket;
      if Previous /= No_Socket then
         Close_Socket (Previous);
      end if;
   exception
      when Socket_Error => null;
   end Close;

   procedure Ready (Socket : Socket_Type; Writing : Boolean; Deadline : Time) is
      Read_Set, Write_Set : Socket_Set_Type;
      State : Selector_Status;
      Now : constant Time := Clock;
   begin
      if Now >= Deadline then
         raise IO_Timeout;
      end if;
      if Writing then
         Set (Write_Set, Socket);
      else
         Set (Read_Set, Socket);
      end if;
      Check_Selector (Null_Selector, Read_Set, Write_Set, State,
                      Selector_Duration'Min (1.0, To_Duration (Deadline - Now)));
      if Clock >= Deadline then
         raise IO_Timeout;
      end if;
   end Ready;

   procedure Send (Socket : Socket_Type; Text : String; Deadline : Time) is
      Data : Stream_Element_Array (1 .. 4 + Stream_Element_Offset (Text'Length));
      Count : constant Unsigned_32 := Unsigned_32 (Text'Length);
      Pos : Stream_Element_Offset := Data'First;
      Last : Stream_Element_Offset;
   begin
      if Text'Length not in 1 .. Max_Response then
         raise Invalid_Message;
      end if;
      for I in 1 .. 4 loop
         Data (Stream_Element_Offset (I)) := Stream_Element (Shift_Right (Count, 8 * (4 - I)) and 255);
      end loop;
      for Ch of Text loop
         Data (Pos + 4) := Character'Pos (Ch);
         Pos := Pos + 1;
      end loop;
      Pos := Data'First;
      while Pos <= Data'Last loop
         Ready (Socket, True, Deadline);
         begin
            Send_Socket (Socket, Data (Pos .. Data'Last), Last);
            if Last < Pos then
               raise Disconnected;
            end if;
            Pos := Last + 1;
         exception
            when E : Socket_Error =>
               if Resolve_Exception (E) not in Resource_Temporarily_Unavailable | Interrupted_System_Call then
                  raise Disconnected;
               end if;
         end;
      end loop;
      Shutdown_Socket (Socket, Shut_Write);
   end Send;

   function Receive (Socket : Socket_Type; Limit : Positive; Deadline : Time) return String is
      procedure Read_Some (Data : out Stream_Element_Array; Last : out Stream_Element_Offset) is
      begin
         loop
            Ready (Socket, False, Deadline);
            begin
               Receive_Socket (Socket, Data, Last);
               return;
            exception
               when E : Socket_Error =>
                  if Resolve_Exception (E) not in Resource_Temporarily_Unavailable | Interrupted_System_Call then
                     raise Disconnected;
                  end if;
            end;
         end loop;
      end Read_Some;

      procedure Read_All (Data : out Stream_Element_Array) is
         Pos : Stream_Element_Offset := Data'First;
         Last : Stream_Element_Offset;
      begin
         while Pos <= Data'Last loop
            Read_Some (Data (Pos .. Data'Last), Last);
            if Last < Pos then
               raise Disconnected;
            end if;
            Pos := Last + 1;
         end loop;
      end Read_All;

      Header : Stream_Element_Array (1 .. 4);
      Count : Unsigned_32 := 0;
   begin
      Read_All (Header);
      for B of Header loop
         Count := Shift_Left (Count, 8) or Unsigned_32 (B);
      end loop;
      if Count = 0 or else Count > Unsigned_32 (Limit) then
         raise Invalid_Message;
      end if;
      declare
         Data : Stream_Element_Array (1 .. Stream_Element_Offset (Count));
         Extra : Stream_Element_Array (1 .. 1);
         Last : Stream_Element_Offset;
      begin
         Read_All (Data);
         Read_Some (Extra, Last);
         if Last /= 0 then
            raise Invalid_Message;
         end if;
         return Text : String (1 .. Natural (Count)) do
            for I in Text'Range loop
               Text (I) := Character'Val (Data (Stream_Element_Offset (I)));
            end loop;
         end return;
      end;
   end Receive;
end Market.Data_Access.Wire;