# Administrator installation and rollback (Debian 13)

This is an **operator-only** runbook. The [DATA-ACCESS-002 qualification
record](../tasks/DATA-ACCESS-002.md) covers the earlier installed service, not
acceptance of a new build. Candidate artifacts are not trusted installation
inputs. Installation, provisioning, authenticated collection, and normalized
disclosure are separate decisions. Do not enable at boot during acceptance or
use a credential-bearing workstation as a public CI runner.

## Preflight: choose and record the development trust model

- For a **restricted deployment**, verify the effective UID, groups and
  privileges of the editor, extension host, terminal and agent, not just the
  login shell. Check delegated administration, service-account access,
  capabilities, privileged containers/VMs, host-management sockets and editor
  integrations. Ensure none can act for the administrator. A container needs
  demonstrated UID, mount, socket and control-plane isolation; rootless Docker
  alone is not evidence. Use a non-client identity as a negative control.
- DATA-ACCESS-002 explicitly accepts continued engineering under the shared
  operator identity (`OPERATOR_ACCEPTED_SHARED_DEVELOPMENT_IDENTITY`). This is
  **not** a restricted-identity pass and does not authorize agent use of the
  authenticated service. The same UID cannot distinguish the operator from an
  agent. Do not grant socket membership just for candidate work. Pause agent
  execution and keep operator build/admin sessions and the provisioning
  channel outside the editor and agent terminal. This is procedural separation,
  not containment of a malicious or compromised agent.
- In either model check direct unprivileged read/write denial on the specified
  private and trusted paths (including ancestors, symlinks, ACLs and mounts).
  A permissions check does not rule out delegated administrative access. Do
  not inspect credential contents or process environments to test denial.
  Confirm hosted jobs remain synthetic and have no credential-bearing runner,
  files or session. Report only pass/fail/not-run, not host security details.

## Review and stage

1. Independently review and select the commit. Use fresh build outputs in an
   operator-controlled checkout that is not agent-writable, with reviewed build
   inputs (toolchain, dependency cache, configuration and search paths). The
   candidate workflow needs no second development checkout or toolchain; the
   operator must independently control the trusted build. Build as an
   unprivileged trusted builder in a clean, credential-free environment. Use
   the pinned [Alire tools](../../README.md#build-with-alire-recommended), confirm
   the effective GNAT/GPRbuild paths and dependency solution, and record:

   ```sh
   git status --porcelain
   git rev-parse HEAD 'HEAD^{tree}'
   alr --version
   alr toolchain
   alr show --solve
   alr exec -- gnat --version
   alr exec -- gprbuild --version
   ```

   Run the [full regression matrix](../tasks/DATA-ACCESS-003.md#reproduce-synthetic-checks)
   using synthetic inputs. Build the three production executables via `alr
   build`; the separate data-access test target also builds the loopback fixture.
   **Never** install that fixture, its CA, its test-only provider destination,
   or its unit drop-in on the workstation.

2. Audit the binaries from the normal trusted build. The DATA-ACCESS-003
   `gpr/market_storage_cli.gpr` suppresses the ambient runtime path with `-R` and
   sets `/usr/lib` explicitly, like the service and request CLI projects. This
   supersedes the manual storage-only relink used for the DATA-ACCESS-002
   candidate. Verify the actual ELF search paths even if `ldd` resolves only
   system libraries.

   ```sh
   for name in market-data-service market-data-request market-storage; do
     exe="build/bin/$name"
     readelf -l "$exe"
     readelf -d "$exe"
     env -i PATH=/usr/bin:/bin LC_ALL=C ldd "$exe"
   done
   sha256sum build/bin/market-data-service build/bin/market-data-request \
     build/bin/market-storage deploy/systemd/marketdata.service deploy/systemd/policy.json
   ```

   Require `/usr/lib` as the sole embedded loader path on these builds; reject
   `$ORIGIN` paths into work trees, Alire caches, and any unexpected runtime
   dependency or interpreter. Use `ldd` only on independently trusted binaries.
   Check resolved library targets, their parents, default and configured loader
   directories/cache, NSS/DNS configuration, CA stores, and effective service
   configuration for root control and unprivileged write denial. Check the
   effective unit/drop-ins for unexpected loader or TLS overrides (including
   preload, library paths, and CA overrides). No executable should depend on the
   checkout at runtime. Recheck the hashes if another build runs afterward.
   Keep a private operator record of the commit/tree, versions, hashes,
   dependency resolutions, unit/drop-ins, and acceptance results. Candidate
   hashes are not a substitute for checking the independently built artifacts.

3. Before real credentials, qualify the selected build and unit in a disposable
   Debian 13 systemd guest with **no network except loopback**. Follow
   [the guest harness instructions](../tasks/DATA-ACCESS-001.md#reproduce-the-synthetic-checks)
   with invented values. It checks production encrypted-credential startup and
   status (no collect), then the test-only loopback composition with plaintext
   credential loading, DAC and systemd hardening. The harness checks export
   denial before explicitly enabling it for the invented run in the guest,
   then checks import and repeat import across a service restart. Supplement
   the harness with the exact reviewed policy and artifact hash checks
   (including the installed client), and a same-binary stop/start check for
   ready status, socket recreation, and state preservation. Run this only in
   the guest and discard it afterward. Prior guest results and candidate
   loopback checks do not establish workstation acceptance.

## Install (operator only)

1. Provision a dedicated, non-login `marketdata` UID and `marketdata-clients`
   GID. Confirm `User=marketdata` and `Group=marketdata-clients`; grant ordinary
   client membership only to specifically approved principals and refresh
   their session group lists. Membership permits collection as well as status;
   there is no separate status-only group. Do not make the service identity
   available to development processes.
2. Stop any prior unit, confirm its workers are gone, and retain a reviewed
   rollback set and hashes. As administrator use `install` to stage the verified
   files at the following paths. Keep the containing system directories and
   drop-ins root-controlled. Do not install from the agent's candidate outputs.

   | Component | Location | Owner and mode |
   | --- | --- | --- |
   | Production service | `/usr/local/libexec/market-data-service` | `root:root` `0755` |
   | Client | `/usr/local/bin/market-data-request` | `root:root` `0755` |
   | [Policy](../../deploy/systemd/policy.json) | `/etc/marketdata/policy.json` | `root:root` `0644` |
   | [Unit](../../deploy/systemd/marketdata.service) | `/etc/systemd/system/marketdata.service` | `root:root` `0644` |
   | Credential source directory | `/etc/marketdata/credentials` | `root:root` `0700` |
   | Runtime directory | `/run/marketdata` | service UID/client GID `0750` |
   | Socket | `/run/marketdata/request.sock` | service UID/client GID `0660` |
   | State | `/var/lib/marketdata` | service UID `0700` |
   | Completed archives | `/var/lib/marketdata/archives` | service UID; directories `0700`, files `0600` |

   systemd creates runtime and state directories; the service creates the
   socket and archive directories. Keep `market-storage` in the protected
   operator tooling area, not in the unit, with stable root-controlled executable
   and library paths. Keep private service archives out of Git, development
   homes, shared mounts, and general temporary directories. An authorized
   export goes only into a separately owned
   [private development database](../storage.md#import-an-authorized-normalized-export),
   never the service's archive or qualification database.
3. Verify installed executable, policy, and unit hashes against the trusted
   record, and verify effective loader resolution at the installed paths. Keep
   the policy at `{"v":1,"export":false}` for initial deployment: built-in
   limits remain 10 symbols, 366 inclusive days, 3,000 observations, 10 attempts
   per collection and per rolling minute, 1 MiB/page, 10 s/attempt, 120 s/collection
   and 512 MiB archive capacity. Do not reset the rate ledger, relax sandbox
   settings, or set a test endpoint. Check root ownership, modes, effective ACLs,
   and reviewed unit/drop-ins; run `systemd-analyze verify
   /etc/systemd/system/marketdata.service` and `systemctl daemon-reload`. Leave
   the unit disabled. If any check fails, leave it stopped and fix or roll back.

## Workstation acceptance before real credentials (operator only)

1. After the guest checks and installation verification, keep the workstation
   service disabled and block provider egress for this check. Use invented
   systemd credentials and the installed production composition only. Do not
   issue a collection request or install the guest fixture. Stop if production
   egress cannot be excluded for the synthetic startup check.
2. `systemctl start marketdata.service`; wait for the socket and verify ready
   status with `/usr/local/bin/market-data-request status` as the approved
   ordinary client, including `export_enabled=false`. `Type=exec` alone does
   not establish readiness: startup validates credentials before listening.
   Confirm correct executable identity, unit UID/GID, effective hardening
   settings and limits, and socket/state ownership and modes. Compare the
   effective sandbox, cgroup limits, and stop/restart settings to the template,
   not just to a `systemd-analyze security` score. An outside
   identity must be denied socket access; an allowed client must not be able to
   read private credential/state/archive files or modify executables or
   configuration. Use permission tests, not credential or environment dumps.
   If there is no completed archive yet, verify state/archive directory denial
   now and verify completed archive permissions privately after collection.
   Do not misreport these direct checks as an administrative isolation pass
   under the shared-identity exception.
3. `systemctl stop marketdata.service`; confirm no worker, no socket, and no
   loss of existing archives or ledger. Start once more to confirm socket
   recreation and readiness using the same build and policy, then stop again.
   Keep synthetic and production data separate: never reset or repoint an
   existing production ledger for these checks. Remove the invented credential
   material under operator control before provisioning the real pair.

## Credentials (operator only)

Use dedicated **paper account** credentials for eventual qualification and
confirm entitlement to historical SIP. Paper keys are **not assumed to be
data-only**; compromise may confer broader provider permissions. Do not reuse
other credentials or install live keys. Values must be 1–255 ASCII bytes in
`[A-Za-z0-9._~-]` with no newline or BOM. Use an operator-controlled secret
manager or provisioning channel outside the editor/agent session. Never put
values in environments, shell arguments or history, tracing, agent-visible
output, Git, chat, CI or public logs.

- Preferred: feed each value directly from the trusted provisioning channel
  (on stdin) to `systemd-creds encrypt --name=alpaca-key - OUTPUT` and similarly
  for `alpaca-secret`. Choose the appropriate host/TPM binding for this
  machine. Install ciphertext outputs at `/etc/marketdata/credentials/alpaca-key.cred`
  and `alpaca-secret.cred`, root-only `0600`. Back up encrypted material and
  host binding according to local security policy. Encrypted setup is not
  portable across hosts by default.
- Separately reviewed fallback: provision root-only `0600` files `alpaca-key`
  and `alpaca-secret` under that same directory, and add this root-owned unit
  drop-in. Do not use a service-readable plaintext source as a replacement for
  systemd isolation.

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

## Start with real credentials, rotate, and roll back (operator only)

After workstation acceptance and private provisioning, reverify artifacts and
unit/drop-ins, reload systemd if needed, and start manually with only the
approved access in place. Confirm ready status with export disabled. Stop at
`OPERATOR_AUTHORIZATION_REQUIRED` until explicit authorization for the
[single authenticated check](../tasks/DATA-ACCESS-002.md#operator-only-authenticated-acceptance).
Keep boot startup disabled until acceptance passes. Protect local NSS, DNS and CA
configuration. This template allows `AF_UNIX` for IPC/NSS, `AF_INET` and
`AF_INET6` for DNS/HTTPS, and `AF_NETLINK` for resolver/interface discovery.
It is not a destination firewall: the reviewed adapter fixes the request host
and path. Network egress filtering, if deployed, must still allow DNS and the
provider's authorized TLS connections. PrivateTmp/Devices and read-only system
and hidden home leave the systemd runtime/state exceptions writable.

For rotation: revoke immediately at Alpaca if compromise is suspected, stop
the unit, replace both files as one verified generation under administrator
control, and restart to take a new systemd snapshot. Two file renames are not a
transaction: prepare a complete directory beside the live one and exchange the
two (`mv --exchange -T` on Debian 13). Allow only one such change at a time. The
[provisioning example](../../deploy/examples/openbao/README.md#rotation-as-a-pair)
tests this with invented data and compares systemd alone with central OpenBao
storage; it is not an installed tool. No live reload. Confirm status and
perform the separately authorized operator check before removing known-good
previous configuration. If disabling permanently: stop/disable the unit,
revoke the keys at Alpaca, remove the provisioning material and client-group
membership, and handle private state per the operator's retention policy.
Never delete credential or archive files automatically from the service.

For upgrade/rollback: stop the unit and ensure its workers and socket are gone.
If there is no prior reviewed installation, leave the unit stopped and disabled.
Otherwise back up private state securely, restore the reviewed executables,
unit/drop-ins and policy as a set, verify hashes and permissions, reverify the
unit, reload systemd and repeat manual acceptance before resuming collection.
**Preserve the rate ledger and archives**;
do not restore a stale ledger or change state directories to reset rate limits.
If state integrity is in doubt, keep the service offline until at least a
minute after the last possible attempt, then recover under administrator
control. Keep `/var/lib/marketdata` on a private filesystem with appropriate
capacity; use a hard quota if required. Keep staging and archives on the same
filesystem. There is no automatic retention cleanup.

## If the service does not start or stops

The unit has `Restart=no`, so it stays down after a failure until an
administrator starts it. Normal operation logs nothing. The program has only two
failure lines, and neither names a cause:

| Journal | Check, in this order |
| --- | --- |
| `market-data-service: startup or service failure` | The policy file; owner and mode of the state directory; a second running copy, which holds `service.lock`; the socket path; the credentials |
| The line above and `market-data-service: worker initialization or execution failed` | The format of both credentials. Provision both again and restart |
| Only the worker line, while the service keeps running | One collection or export failed: disk space, then the state directory |
| Neither, but systemd reports a credential error | A credential file is missing or cannot be decrypted |

Leave `service.lock` and the rate ledger `attempts.v1` where they are. After a
reboot, requests are refused as `rate_limited` during the first minute. If a
credential replacement was interrupted, inspect both directories before you
restart; the [provisioning example](../../deploy/examples/openbao/README.md) describes the
states it can leave. See also [troubleshooting](../troubleshooting.md).

## Upgrade for normalized dataset export

This is an administrator checklist, **not** permission to deploy or disclose
data. The DATA-ACCESS-002 operator qualification covered the original service;
it does not qualify a new installed binary. Keep `export:false` until separate
operator approval of the intended principals, runs and data-use conditions.

1. Follow [Review and stage](#review-and-stage) for the exact selected build:
   record commit/tree, confirm pinned tools and dependencies, build normally,
   run the synthetic matrix (including `test-data-access` and
   `test-export-import`), audit and hash the artifacts, and repeat the systemd
   guest harness with `market-storage`. Do not install the test-only TLS binary,
   CA or overrides on the host.
2. Stop the unit; verify that the previous service and workers have exited and
   the socket is gone. Retain the reviewed rollback executables, unit/drop-ins,
   policy and hashes. Securely back up private state but **preserve the live
   archives and current rate ledger** in place. Do not change credential loading,
   the state location, archive permissions or resource budgets. Install only
   the audited executables under root control as above; `market-storage` is
   client tooling, never part of the credential-bearing service unit.
3. Verify installed hashes, modes, dependencies and effective configuration.
   Verify the unit, reload systemd if needed, and start it. Confirm ready status
   and `export_enabled=false` with the ordinary authorized client. Check that
   the new `import-export` receives `export_disabled` without disclosing data
   (use an invented valid ID and disposable private destination). On a previous
   service the same CLI instead reports `unsupported_export_contract`; it never
   requests legacy export. Check old-client status, then stop/start to confirm
   socket recreation and preserved state. Do not collect or disclose real data
   as part of these compatibility checks.
4. If any acceptance check fails, stop and restore the prior reviewed set,
   recheck hashes/permissions, reload and repeat readiness checks. Do not
   restore a stale ledger or reset limits. SQLite schema v1 and archive layout
   did not change, so rollback requires no data migration.