# Security

This bootstrap handles offline market-data fixtures. It has no order submission
path and does not require a brokerage account or API credentials.

Do not include credentials, account details, private strategies, or raw broker
responses in public issues. Report a sensitive vulnerability through a private
channel to the maintainer. If no private channel is available, open an issue
requesting contact without publishing the sensitive details.

For accidental credential exposure, revoke or rotate the credential first.
Deleting the current file does not invalidate the credential or erase Git
history, logs, artifacts, or other copies.

Future adapters should avoid logging authentication material and should receive
only the permissions they need. Keep public CI isolated from authenticated
broker sessions and private runtime storage. See [privacy.md](docs/privacy.md)
for repository and runtime boundaries.
