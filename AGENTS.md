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
- For authenticated market data, agents may use only an operator-installed,
  explicitly authorized local market-data service under a restricted identity.
  Never read credentials, modify the installed service or its configuration,
  access trading APIs, or publish actual datasets. Repository and prompt rules
  supplement OS enforcement; they do not isolate credentials.
- Build changed code and run the documented offline checks. Add meaningful
  coverage for changed behavior, especially validation and failure handling;
  avoid tests that merely repeat the implementation.
- Document what you build in the same pull request; no later documentation
  task does it for you. For new or changed behavior, update the Ada
  specification comments (package purpose; subprogram contracts with
  parameters, results and exceptions; types, record components, enumeration
  literals and constants; ownership, lifecycle and concurrency; units,
  precision and time semantics), the affected guides under `docs/`
  (architecture, developer, CLI and HTTP), the compiled examples in
  `examples/ada/` when they show the changed API, and
  `docs/gnatdoc/api-scope.json` for new specifications or `gpr/` projects.
  Follow `docs/documentation-standard.md`. A feature that builds and passes
  its tests but leaves this undone is not complete.
- Before requesting review, work through the feature checklist in
  `docs/documentation-standard.md`: run `make test-docs docs-guard
  docs-inventory` (Python and Git only) and, with GNATdoc, `alr -n exec --
  make docs-check docs-coverage` (both need Sparrow through Alire), then list
  the documentation changes and check results in the pull request. A change
  with no observable contract change says why no documentation changed.
- The documentation site publishes whole the public specifications and the
  package bodies of every library whose `publication` is `published` in
  `docs/gnatdoc/api-scope.json`, and
  the guides in `docs/` and the examples they show as rendered pages. If you
  change one of these files, review it as published text, refresh the
  evidence with `alr -n exec -- make docs-source-pin-adopt`, and list the
  files it newly authorizes or changes in the pull request. A new Markdown file in `docs/`
  is published or listed with a reason as unpublished
  (`docs/documentation-standard.md`).
- Run Make and Alire from the repository root. Use `gpr/` paths for direct
  invocations of shared GNAT projects; keep test and dependency-probe GPRs with
  their components and build output under root `build/`.
- Keep changes focused. Document observable behavior and any verification that
  could not be completed. Do not claim a collector or broker integration works
  without evidence.
- New original framework code uses Apache-2.0. Preserve third-party notices and
  check licenses when adding dependencies; do not create a separate licensing
  approval workflow.
