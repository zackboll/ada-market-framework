--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO;
with Market.Data_Access; use Market.Data_Access;
with Market.Data_Access.Native;
with Market.Data_Access.Policy;
with Market.Data_Access.Service;
with Market.Data_Access.Worker;

procedure Market_Data_Service is
   use type Native.C.int;
   Child : Boolean := False;
begin
   if Native.Initialize /= 1 then
      raise Invalid_Message;
   end if;
   if Argument_Count = 0 then
      Service.Run (Policy.Default_Config);
   elsif Argument_Count = 2 and then Argument (1) = "--config" then
      Service.Run (Argument (2));
   elsif Argument_Count = 2 and then Argument (1) = "--worker" then
      Child := True;
      Worker.Run (Policy.Load (Argument (2)));
   elsif Argument_Count = 2 and then Argument (1) = "--check" then
      Child := True;
      Worker.Check_Credentials;
   else
      raise Invalid_Message;
   end if;
exception
   when others =>
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
        (if Child then "market-data-service: worker initialization or execution failed"
         else "market-data-service: startup or service failure"));
      Set_Exit_Status (Failure);
end Market_Data_Service;