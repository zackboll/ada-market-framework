# Working on this repository

- Follow the user's current task and authorization. These instructions guide
  implementation; they do not add permission or review gates.
- Keep the bootstrap small: Ada core, offline fixtures, then an Alpaca data
  collector. Add orders, other brokers, a GUI, or distributed services only when
  they are part of the requested task.
- Prefer Ada. Keep provider-specific HTTP, authentication, and response parsing
  behind an adapter; keep domain code usable without network access.
- Use synthetic public fixtures. Never commit credentials, downloaded market
  datasets, account information, private strategy code, or runtime logs.
- Public builds and checks must work without secrets or the private application.
  Do not give untrusted CI jobs access to private files or broker sessions.
- Build changed code and run the documented offline checks. Add meaningful
  coverage for changed behavior, especially validation and failure handling;
  avoid tests that merely repeat the implementation.
- Keep changes focused. Document observable behavior and any verification that
  could not be completed. Do not claim a collector or broker integration works
  without evidence.
- New original framework code uses Apache-2.0. Preserve third-party notices and
  check licenses when adding dependencies; do not create a separate licensing
  approval workflow.
