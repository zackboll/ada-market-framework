# Local filesystem policy

`gpr/market_filesystem.gpr` provides `Market.Filesystem.Paths` and
`Market.Filesystem.Privacy`. It uses only the core (for the `Market` parent),
the Ada/GNAT runtime and Linux/glibc. Neither SQLite nor the collector dictates
its policy or links into it. There are no new production Alire dependencies.
See [INFRA-002](https://github.com/zackboll/ada-market-framework/blob/main/docs/tasks/INFRA-002.md) for compiled probes and the capability matrix.

## Paths outside Git

Paths are anchored to the current directory if relative. The walker checks
`.git` markers on existing ancestors of both the supplied route and its
resolved route, including symlink targets. Any existing `.git` entry counts:
ordinary repository directories, linked worktree files, and even dangling
markers. A literal `.git` component is rejected. Only a definite missing
entry is treated as absent; an inaccessible or ambiguous lookup fails closed.
The policy is marker-based, not a Git command or a check of Git configuration.

Repeated separators (including root) and directory trailing separators are
accepted. Dot and parent traversal through **existing** directories outside
Git retain filesystem semantics, including `alias/..`. A missing suffix can
contain only ordinary components. It is validated in full, including space
for archive files, before creating anything. A later OS failure can leave
private parent directories; parent creation is not transactional. Existing
directory aliases outside Git are allowed. Dangling links are not treated as
missing targets. For SQLite, the last component must be a filename and is
never followed if it is a symlink.

**Compatibility tightening:** collection used to check only the resolved
output location. An output supplied through a checkout but pointing outside is
now refused. Both callers also reject a supplied route that traverses a
checkout and then leaves via `..`, as well as paths where the checks cannot
distinguish absence from failure. Symlink targets are checked by their resolved
location, not by parsing intermediate text inside the symlink. Paths are Linux
byte strings, with no embedded NUL, at most 4,095
bytes after absolutizing/resolving, and at most 255 bytes per component; the
filesystem may impose stricter limits. Use stable directories and a stable
working directory. The walk, metadata checks and later writes are **not**
race-proof against someone replacing directory entries or moving mounts.

## Creation, publication and ownership

- Fresh archive parents, `.incomplete-*` directories and `raw/` use mode `0700`.
  Creation never grants group/other bits. Existing archive parents are not
  chmodded; use a trusted private location even when the path is accepted.
- The collector owns the temporary directory until successful publication and
  removes only its unpublished tree on failure, best effort. File streams
  are closed on success and unwinding. `renameat2(RENAME_NOREPLACE)` publishes
  a complete `run-*` atomically, without replacing even an empty destination.
  There is no fallback on filesystems without support and no new fsync or
  power-loss guarantee. The manifest, payload bytes and importer contract
  are unchanged.
- SQLite requires an existing directory owned by the effective user with
  access bits `0700`. Main files and rollback journals must be owned by that
  user, regular and single-linked, with no group/other bits. Final symlinks are
  detected with `lstat`. Any `-wal`/`-shm` entry or unsafe `-journal` is rejected.
- `open(O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC, 0600)` reserves a new DB. The
  helper owns the descriptor, sets exact `0600` (even under a restrictive
  umask), and closes it. On metadata/close failure it attempts to remove only
  the new reservation. If another creator wins, validate its DB as existing;
  do not initialize, remove or change its mode. A later failed schema setup
  rolls back/closes SQLite and can leave an empty private reservation as before.
  No creation changes the process-global umask.

## SQLite locking and unsupported WAL

The storage backend alone inspects the SQLite header. `lstat` does not open a
file descriptor; opening/closing a separate descriptor for the DB **in the
parent** could release the parent's POSIX record locks, even if a different
connection acquired them. The native probe reads the first 20 bytes in a
waited-for child before SQLite opens the file. It detects version 2 in either
SQLite format byte, rejecting WAL without opening SQLite or creating sidecars.
Short/foreign headers still go through read-only SQLite validation; native
errors and unsupported journal format stay separate failure categories.

The forked child uses only async-signal-safe operations (`open`, `pread`,
`_exit`), no Ada runtime, allocation, logging or SQLite calls. It retries
interrupted I/O, and the parent retries `waitpid` on `EINTR`; `_exit` closes
child descriptors. This is suitable for independent connections in a
multithreaded application subject to the usual `fork` constraints: process-wide
at-fork hooks must be safe, and application SIGCHLD handlers or broad waiters
must not reap this child. Sandboxes that disallow fork/wait cannot open an
existing DB through this backend. Do not open/close raw DB descriptors in the
parent elsewhere. One connection is not for concurrent calls by multiple tasks.

## Running the regressions

`alr exec -- make test-filesystem` uses only synthetic files in private `/tmp`
directories and independent Git, Python stat, and SQLite oracles. It drives
the actual collector (fake transport), importer, and SQLite backend as well
as the shared package. The independent process must see `SQLITE_BUSY` before
and after a second backend open/close until the holder rolls back. Run once
unprivileged (EACCES) and optionally as root **inside an isolated test
container** (foreign-owner checks). Neither run needs network access.