--  SPDX-License-Identifier: Apache-2.0

with Alpaca.Collector;
private with Alpaca.HTTPS_Credentials;

package Alpaca.HTTPS is
   type Client is limited new Collector.Transport with private;
   procedure Check_Environment (Provenance, Output_Path : String);
   --  Preflight and bind the credential snapshot to this collection/sync
   --  client. Use a fresh client for a new operation or credential rotation.
   procedure Check_Environment (Connection : in out Client; Provenance, Output_Path : String);
   --  Bind a fresh client from two bounded credential files in a trusted
   --  directory. Values never enter the process environment.
   procedure Load_Files (Connection : in out Client; Key_Path, Secret_Path : String);

   overriding procedure Get
     (Connection : in out Client; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Collector.Response);

private
   type Client is limited new Collector.Transport with record
      Credentials : HTTPS_Credentials.Snapshot;
   end record;
end Alpaca.HTTPS;