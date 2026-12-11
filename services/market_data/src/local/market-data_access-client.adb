--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time; use Ada.Real_Time;
with GNAT.Sockets; use GNAT.Sockets;
with Market.Data_Access.Wire;

package body Market.Data_Access.Client is
   package J renames Protocol.J;
   use type J.Kind;

   function Exchange (Item : Protocol.Request; Path : String := Default_Socket) return String is
      Socket : Socket_Type := No_Socket;
      State : Selector_Status;
      Text : constant String := Protocol.Encode (Item);
   begin
      if Text'Length > Max_Request then
         raise Invalid_Message;
      end if;
      Create_Socket (Socket, Family_Unix, Socket_Stream);
      Connect_Socket (Socket, Unix_Socket_Address (Path), 1.0, Status => State);
      if State /= Completed then
         raise Unavailable;
      end if;
      Wire.Prepare (Socket);
      Wire.Send (Socket, Text, Clock + Seconds (2));
      return Reply : constant String := Wire.Receive (Socket, Max_Response, Clock + Seconds (130)) do
         Wire.Close (Socket);
      end return;
   exception
      when Invalid_Message =>
         Wire.Close (Socket);
         raise;
      when others =>
         Wire.Close (Socket);
         raise Unavailable;
   end Exchange;

   function Succeeded (Reply : String) return Boolean is
      Doc : J.Document (64, Max_Response);
      OK : Boolean;
      Item : J.Node_Count;
   begin
      J.Parse (Doc, Reply, OK);
      Protocol.Check_Object (Doc);
      Item := J.Member (Doc, J.Root, "ok");
      if Protocol.Integer_Field (Doc, "v") /= 1 or else
        J.Kind_Of (Doc, Item) not in J.True_Kind | J.False_Kind
      then
         raise Invalid_Message;
      end if;
      return J.Boolean_Value (Doc, Item);
   end Succeeded;
end Market.Data_Access.Client;