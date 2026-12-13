--  SPDX-License-Identifier: Apache-2.0

package Market.Web is
   --  Root of the loopback HTTP server (`gpr/market_http.gpr`). The public
   --  child `Market.Web.Server` runs the server; private children provide the
   --  JSON responses, synthetic fixtures, query reading and embedded browser
   --  assets. Internal to the repository's server executables; not a
   --  supported library interface. The architecture, routes and limits are
   --  described in `docs/web-architecture.md`.
end Market.Web;