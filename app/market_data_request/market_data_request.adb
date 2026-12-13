--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Data_Access; use Market.Data_Access;
with Market.Data_Access.Client;
with Market.Data_Access.Protocol; use Market.Data_Access.Protocol;

--  `market-data-request` (`gpr/market_data_request.gpr`): command-line
--  client of the local market-data service. See `docs/data-access.md`.
--
--  Usage: `market-data-request [--socket PATH] status`,
--  `market-data-request [--socket PATH] collect --symbols LIST --start DATE
--  --end DATE --asof DATE` (the four options in any order, each once; LIST
--  holds 1 to `Max_Symbols` comma-separated symbols of 1 to 32 bytes) or
--  `market-data-request [--socket PATH] export RUN_ID`. The socket defaults
--  to `Market.Data_Access.Default_Socket`. Sends one request, which the
--  service validates, and prints the service's JSON reply.
--
--  Exit status: 0 the reply reports success; 1 the reply reports a
--  failure; 2 invalid arguments (prints the usage); 3 the service is
--  unavailable, the request is too long or the reply is malformed.
procedure Market_Data_Request is
   function Parse (At_Arg : Positive) return Request is
      Args : constant Integer := Argument_Count - At_Arg;
   begin
      if Args = 0 and then Argument (At_Arg) = "status" then
         return (Op => Status);
      elsif Args = 1 and then Argument (At_Arg) = "export" and then Valid_Run_ID (Argument (At_Arg + 1)) then
         return (Export, To_Unbounded_String (Argument (At_Arg + 1)));
      elsif Args = 8 and then Argument (At_Arg) = "collect" then
         return Item : Request (Collect) do
            for Pair in 0 .. 3 loop
               declare
                  Flag : constant String := Argument (At_Arg + 1 + Pair * 2);
                  Value : constant String := Argument (At_Arg + 2 + Pair * 2);
               begin
                  if Flag = "--symbols" and then Item.Symbols.Is_Empty then
                     if Value'Length not in 1 .. Max_Symbols * 33 - 1 then
                        raise Invalid_Message;
                     end if;
                     declare
                        Mark : Natural := Value'First;
                     begin
                        for I in Value'Range loop
                           if Value (I) = ',' then
                              Item.Symbols.Append (Value (Mark .. I - 1));
                              Mark := I + 1;
                           end if;
                        end loop;
                        Item.Symbols.Append (Value (Mark .. Value'Last));
                     end;
                  elsif Flag = "--start" and then Length (Item.First) = 0 and then Value'Length = 10 then
                     Item.First := To_Unbounded_String (Value);
                  elsif Flag = "--end" and then Length (Item.Last) = 0 and then Value'Length = 10 then
                     Item.Last := To_Unbounded_String (Value);
                  elsif Flag = "--asof" and then Length (Item.Asof) = 0 and then Value'Length = 10 then
                     Item.Asof := To_Unbounded_String (Value);
                  else
                     raise Invalid_Message;
                  end if;
               end;
            end loop;
            if Item.Symbols.Length not in 1 .. Max_Symbols or else
              (for some Symbol of Item.Symbols => Symbol'Length not in 1 .. 32)
            then
               raise Invalid_Message;
            end if;
         end return;
      end if;
      raise Invalid_Message;
   end Parse;

   Usage : constant String := "market-data-request [--socket PATH] " &
     "{status | collect --symbols LIST --start DATE --end DATE --asof DATE | export RUN_ID}";
begin
   if Argument_Count = 1 and then Argument (1) = "--help" then
      Put_Line (Usage);
      return;
   end if;
   if Argument_Count = 0 then
      raise Invalid_Message;
   end if;
   declare
      Custom : constant Boolean := Argument (1) = "--socket";
      Item : constant Request := Parse (if Custom then 3 else 1);
   begin
      declare
         Reply : constant String := Client.Exchange (Item, (if Custom then Argument (2) else Default_Socket));
         Success : constant Boolean := Client.Succeeded (Reply);
      begin
         Put_Line (Reply);
         Set_Exit_Status (if Success then 0 else 1);
      end;
   exception
      when Client.Unavailable | Invalid_Message =>
         Put_Line (Standard_Error, "market-data-request: service unavailable");
         Set_Exit_Status (3);
   end;
exception
   when Invalid_Message | Constraint_Error =>
      Put_Line (Standard_Error, Usage);
      Set_Exit_Status (2);
end Market_Data_Request;