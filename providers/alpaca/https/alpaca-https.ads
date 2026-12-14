--  SPDX-License-Identifier: Apache-2.0

with Alpaca.Collector;
private with Alpaca.HTTPS_Credentials;

package Alpaca.HTTPS is
   --  Production transport (`market_alpaca_http.gpr`): one HTTPS GET to
   --  `Endpoint` per call through the system libcurl. It verifies the
   --  certificate chain and host name, uses HTTP/1.1 and HTTPS only, and
   --  disables redirects, proxies, tracing and content decoding. The key
   --  and secret are sent in the `APCA-API-KEY-ID` and
   --  `APCA-API-SECRET-KEY` headers. They come from the environment
   --  variables `APCA_API_KEY_ID` and `APCA_API_SECRET_KEY`, or from two
   --  files (`Load_Files`); each is 1 to 255 characters of
   --  `A-Z a-z 0-9 . _ ~ -`. `SSLKEYLOGFILE` must not be set. Requests,
   --  URLs, retry hints and HTTP 200 bodies that contain either value
   --  literally are refused or discarded. The design, deadlines and limits
   --  are described in `docs/https-transport.md`.
   --
   --  Qualification uses loopback TLS peers with a disposable CA and a
   --  test destination body; the production destination and system trust
   --  store are not exercised by the offline tests, and the credential
   --  checks are literal-text checks, not a general secret detector.

   --  HTTPS transport with a bound credential snapshot, taken at the first
   --  `Check_Environment`, `Load_Files` or `Get`. Use one client per
   --  operation and task, and a fresh client after credential rotation.
   type Client is limited new Collector.Transport with private;
   --  Checks the environment with a temporary snapshot: valid environment
   --  credentials, no `SSLKEYLOGFILE`, and no credential text in the
   --  request file or the output path (literal or normalized).
   --  @param Provenance Request file text.
   --  @param Output_Path Archive directory.
   --  @exception Error A check fails.
   procedure Check_Environment (Provenance, Output_Path : String);
   --  Preflight and bind the credential snapshot to this collection/sync
   --  client. Use a fresh client for a new operation or credential rotation.
   --  The same checks as the other overload; the environment credentials
   --  are bound unless Connection already holds a snapshot.
   --  @param Connection Client to bind.
   --  @param Provenance Request file text.
   --  @param Output_Path Archive directory.
   --  @exception Error A check fails.
   procedure Check_Environment (Connection : in out Client; Provenance, Output_Path : String);
   --  Bind a fresh client from two bounded credential files in a trusted
   --  directory. Values never enter the process environment.
   --  Each file holds exactly the value, 1 to 255 characters, with no
   --  trailing newline. The caller is responsible for the directory and
   --  file permissions.
   --  @param Connection Client without a snapshot.
   --  @param Key_Path File holding the key ID.
   --  @param Secret_Path File holding the secret key.
   --  @exception Error `SSLKEYLOGFILE` is set, a file cannot be read or has
   --  an invalid value, or Connection already holds a snapshot.
   procedure Load_Files (Connection : in out Client; Key_Path, Secret_Path : String);

   --  Performs one request, as specified for `Collector.Get`. Credentials
   --  are bound from the environment first if needed. Failures are
   --  reported in Reply: less than 1 ms left gives `Transient`; a query
   --  with spaces, control characters, `#` or a malformed escape, or
   --  credential text in the query (also after one percent-decoding), the
   --  URL or a 200 body gives `Unsafe_Response`; invalid credentials,
   --  `SSLKEYLOGFILE` or a libcurl initialization failure give
   --  `Permanent`. Only HTTP 200 bodies are
   --  returned; retry hints that contain credential text are dropped.
   --  @param Connection Client to use.
   --  @param Query Query string; the URL is `Endpoint` & `?` & Query.
   --  @param Timeout Time left for connection and transfer, rounded down
   --  to whole milliseconds.
   --  @param Max_Bytes Largest body to accept.
   --  @param Reply Outcome, status, body and retry hints.
   overriding procedure Get
     (Connection : in out Client; Query : String; Timeout : Duration;
      Max_Bytes : Positive; Reply : out Collector.Response);

private
   --  The client holds nothing but its credentials; each `Get` creates and
   --  releases its own libcurl handle.
   --  @field Credentials Snapshot bound once, then used by every request.
   type Client is limited new Collector.Transport with record
      Credentials : HTTPS_Credentials.Snapshot;
   end record;
end Alpaca.HTTPS;