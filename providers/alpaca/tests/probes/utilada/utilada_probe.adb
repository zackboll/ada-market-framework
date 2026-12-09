--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Util.Http.Clients.Curl;
with Util.Http.Clients; use Util.Http.Clients;

procedure Utilada_Probe is
begin
   Util.Http.Clients.Curl.Register;
   declare
      Request : Client;
      Answer : Response;
   begin
      Request.Set_Timeout (Duration'Value (Argument (2)));
      Request.Get (Argument (1), Answer);
      Put_Line ("status=" & Answer.Get_Status'Image);
      declare
         Body_Text : constant String := Answer.Get_Body;
      begin
         Put_Line ("bytes=" & Body_Text'Length'Image);
      end;
   end;
exception
   when Connection_Error => Put_Line ("connection_error");
end Utilada_Probe;