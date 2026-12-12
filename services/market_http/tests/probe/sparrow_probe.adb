--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Probe_Routes;
with Sparrow.Http.Routers;
with Sparrow.Http.Servers;
with Sparrow.IO.Sockets;

--  Deliberately independent of all Market packages.
procedure Sparrow_Probe is
   use Sparrow.Http;
   use Sparrow.IO.Sockets;
   Routes : Routers.Router (4);
begin
   Routers.Add (Routes, Get, "/", Probe_Routes.Show'Access);
   Routers.Add (Routes, Get, "/probe", Probe_Routes.Show'Access);
   Routers.Add (Routes, Get, "/probe-asset-bound", Probe_Routes.Show'Access);
   Routers.Add (Routes, Post, "/probe-body", Probe_Routes.Show'Access);
   Servers.Run
     ((Address => Loopback, Port => Port_Number'Value (Ada.Command_Line.Argument (1)),
       Reactors => 1, Workers => 1, Max_Connections => 4, Idle_Timeout => 1_500,
       Limits => (Max_Head_Length => 4_096, Max_Body_Length => 2_048, Max_Streamed_Length => 0),
       Access_Log => False, Http_2 => False, Compression => False, others => <>), Routes);
   Routers.Free (Routes);
end Sparrow_Probe;