# Security

The framework has no order submission path. The core libraries, examples, tests
and public builds need no brokerage account and no credentials.

Some optional programs handle private material on the operator's machine:

- `market-alpaca`, `market-sync sync` and the worker of `market-data-service`
  read a provider key pair. See [data access](docs/data-access.md) and the
  [service installation guide](docs/deployment/marketdata-service.md).
- The history, collection and research web programs each check a local bearer
  token. They listen on 127.0.0.1 only, without TLS.
- Databases, archives and exports hold downloaded market data.

[Operating local services](docs/operations.md) describes how to run them.

## Reporting

Do not include credentials, account details, private strategies, or raw broker
responses in public issues. Report a sensitive vulnerability through a private
channel to the maintainer. If no private channel is available, open an issue
requesting contact without publishing the sensitive details.

For accidental credential exposure, revoke or rotate the credential first.
Deleting the current file does not invalidate the credential or erase Git
history, logs, artifacts, or other copies.

## Rules for changes

Code must never log authentication material, and a component receives only the
permissions it needs. Keep public CI isolated from authenticated
broker sessions and private runtime storage. See [privacy.md](docs/privacy.md)
for repository and runtime boundaries.
