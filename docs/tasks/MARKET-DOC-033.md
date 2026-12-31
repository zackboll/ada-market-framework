# MARKET-DOC-033 — Getting started

A new developer can now go from an empty machine to a program of their own:
[getting started](../getting-started.md) covers the tools, the first offline
run with Debian packages or Alire, the repository layout, the compiled
examples, which project file to import, and an application outside the source
tree.

- **The application.** [`examples/consumer`](../../examples/consumer) has the
  project file, the Alire manifest and one program that uses two libraries and
  handles a rejected bar.
- **Its check.** `make test-getting-started` copies it to a new directory
  outside the source tree and builds it with GPRbuild. The environment holds
  only `PATH`, `HOME` (the new directory) and `GPR_PROJECT_PATH`.
  `make test-getting-started-alire` builds the same application with Alire from
  its manifest alone. Both compare the output with the text in the guide. The
  directory is removed after success and kept after a failure or with
  `KEEP_APP=1`. The link to the checkout is removed first, on its own.
- **Hosted.** The Debian job runs the first check and the Alire job the second.
- **The guide cannot drift.** Every `ada` and `text` fence must be a verbatim
  part of these files ([MARKET-DOC-037](MARKET-DOC-037.md)).

A pin with a commit instead of a path was built and run once by hand against
`f0c61ad`. It is not part of the automatic checks, because it needs the network.
