--  SPDX-License-Identifier: Apache-2.0

with Market.Data_Access.Policy;

package Market.Data_Access.Worker is
   procedure Check_Credentials;
   procedure Run (Config : Policy.Configuration);
end Market.Data_Access.Worker;