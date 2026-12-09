--  SPDX-License-Identifier: Apache-2.0

with Alpaca.Collector;

package Alpaca.HTTPS is
   type Client is limited new Collector.Transport with private;
   procedure Check_Environment (Provenance, Output_Path : String);

   overriding procedure Get
     (Connection : in out Client; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Collector.Response);

private
   type Client is limited new Collector.Transport with null record;
end Alpaca.HTTPS;