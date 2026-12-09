--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with Sparrow.Client; use Sparrow.Client;

procedure Sparrow_Probe is
   Trust : aliased constant String := Argument (2);
   Answer : Response;
begin
   Get (Argument (1), Answer,
        Headers => "APCA-API-KEY-ID: invented-key.for_https~tests" & ASCII.LF &
                   "APCA-API-SECRET-KEY: invented-secret.for_https~tests",
        Using => (Positive'Value (Argument (3)), Positive'Value (Argument (3)),
                  Positive'Value (Argument (4)), False,
                  (if Trust = "-" then null else Trust'Unchecked_Access)));
   Put_Line ("status=" & Status (Answer)'Image);
   Put_Line ("retry=" & Header (Answer, "Retry-After"));
   Put_Line ("reset=" & Header (Answer, "X-RateLimit-Reset"));
   Put ("body=" & Content (Answer));
exception
   when Request_Error => Put_Line ("request_error");
end Sparrow_Probe;