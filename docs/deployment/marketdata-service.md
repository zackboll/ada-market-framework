# Administrator installation and rollback (Debian 13)

This is a manual deployment guide, not authorization to deploy under
DATA-ACCESS-001. **Do not run the production collector with real credentials
until the operator approves the reviewed deployment under DATA-ACCESS-002.**
Do not use a credential-bearing workstation as a public CI runner.

## Review and stage

1. Select and record the independently reviewed Git commit (`git rev-parse
   HEAD`) and verify a clean tree. Build as a nonprivileged builder in a trusted
   checkout with the pinned [Alire tools](../../README.md#build-with-alire-recommended).
   Run `alr exec -- make test-data-access`. Build `market_data_service.gpr`
   and `market_data_request.gpr` (or `alr build`). **Never** install the TLS test
   executable or copy artifacts from an agent-writable tree without separately
   reviewing and verifying the artifacts. Inspect `readelf -d` and `ldd` in the
   trusted build (the only embedded library search path is `/usr/lib`); no
   libraries, RPATH/RUNPATH directories, CA files, DNS/NSS
   configuration, or loader environment may be writable by the agent.
2. Record SHA-256 of both binaries, selected policy and unit (`sha256sum`
   on the trusted build artifacts); verify the same hashes after copying.
   Record the dependencies and unit drop-ins too. Keep the prior reviewed
   artifacts and hashes for rollback. Neither binaries nor configuration may
   live under an agent-writable path or depend on the checkout at runtime.
3. As administrator, provision a dedicated `marketdata` UID with no usable
   login and a dedicated `marketdata-clients` GID. Set `User=marketdata` and
   `Group=marketdata-clients` in the service as in the template. Add only the
   approved **restricted** development identity to the client group; refresh
   its group membership on next login/restart. It must have no service UID,
   privileged groups, credential-store access, root, unrestricted sudo, or
   privileged container/socket control. Service `/home` is hidden by systemd;
   do not run development from trusted system/runtime directories.
4. From a root shell, use `install` to place the verified artifacts at
   `/usr/local/libexec/market-data-service` and `/usr/local/bin/market-data-request`
   (`root:root`, `0755`), [unit](../../deploy/systemd/marketdata.service) at
   `/etc/systemd/system/marketdata.service` (`root:root`, `0644`), and
   [policy](../../deploy/systemd/policy.json) at `/etc/marketdata/policy.json`
   (`root:root`, `0644`). The containing directories must be root-controlled.
   `/etc/marketdata/credentials` is root-owned `0700`. systemd creates
   `/run/marketdata` (`0750`, service UID/client-access GID) and
   `/var/lib/marketdata` (`0700`, service UID). Archive files are owner-only;
   the fact that the unit's primary GID is the client group grants no access
   to state or to files in systemd's private credential mount. Do not stage
   private data in Git, `/tmp`, shared mounts or a development home.

## Credentials

Use dedicated **paper account** credentials for eventual qualification and
confirm entitlement to historical SIP. Paper keys are **not assumed to be
data-only**; compromise may confer broader provider permissions. Do not reuse
other credentials. Values must be 1–255 ASCII bytes in `[A-Za-z0-9._~-]` with
no newline or BOM. Use an operator-controlled secret manager or provisioning
channel; never use environment files, shell tracing/history, arguments, repo
files or CI secrets. The broker values must never be visible to the agent.

- Preferred: feed each value directly from the trusted provisioning channel
  (on stdin) to `systemd-creds encrypt --name=alpaca-key - OUTPUT` and similarly
  for `alpaca-secret`. Choose the appropriate host/TPM binding for this
  machine. Install ciphertext outputs at `/etc/marketdata/credentials/alpaca-key.cred`
  and `alpaca-secret.cred`, root-only `0600`. Back up encrypted material and
  host binding according to local security policy. Encrypted setup is not
  portable across hosts by default.
- Fallback: provision root-only `0600` files `alpaca-key` and `alpaca-secret`
  under that same directory, and add this root-owned unit drop-in. Do not use a
  service-readable plaintext source as a replacement for systemd isolation.

  ```ini
  [Service]
  LoadCredentialEncrypted=
  LoadCredential=alpaca-key:/etc/marketdata/credentials/alpaca-key
  LoadCredential=alpaca-secret:/etc/marketdata/credentials/alpaca-secret
  ```

The `CREDENTIALS_DIRECTORY` environment entry is only a path. A trusted worker
uses the files to bind one validated HTTPS snapshot; no values enter the
environment or diagnostics. `LimitCORE=0` and Linux non-dumpable mode reduce
exposure; neither protects against a privileged administrator, kernel or host,
nor promises memory wiping. Disable unwanted crash capture and manage swap and
backups according to the operator's security policy.

## Start, rotate, and roll back

After independent review and separate operator authorization, use
`systemd-analyze verify /etc/systemd/system/marketdata.service`,
`systemctl daemon-reload`, and `systemctl start marketdata.service`. Check
`systemctl status marketdata.service` and request `status` as the restricted
client. Test that unauthorized identities cannot connect or read private state.
Do not enable at boot before verification. Protect local NSS, DNS and CA
configuration. This template allows `AF_UNIX` for IPC/NSS, `AF_INET` and
`AF_INET6` for DNS/HTTPS, and `AF_NETLINK` for resolver/interface discovery.
It is not a destination firewall: the reviewed adapter fixes the request host
and path. Network egress filtering, if deployed, must still allow DNS and the
provider's authorized TLS connections. PrivateTmp/Devices and read-only system
and hidden home leave the systemd runtime/state exceptions writable.

For rotation: revoke immediately at Alpaca if compromise is suspected, stop
the unit, replace both files atomically under administrator control, and
restart to take a new systemd snapshot. No live reload. Confirm status and
perform the separately authorized operator check before removing known-good
previous configuration. If disabling permanently: stop/disable the unit,
revoke the keys at Alpaca, remove the provisioning material and client-group
membership, and handle private state per the operator's retention policy.
Never delete credential or archive files automatically from the service.

For upgrade/rollback: stop the unit and ensure its workers are gone, back up
private state securely, replace reviewed binaries/unit/config together, verify
hashes, reload systemd and restart. **Preserve the rate ledger and archives**;
do not restore a stale ledger or change state directories to reset rate limits.
If state integrity is in doubt, keep the service offline until at least a
minute after the last possible attempt, then recover under administrator
control. Keep `/var/lib/marketdata` on a private filesystem with appropriate
capacity; use a hard quota if required. Keep staging and archives on the same
filesystem. There is no automatic retention cleanup.