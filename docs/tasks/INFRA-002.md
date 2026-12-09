# INFRA-002 — Common Ada filesystem abstraction

Started from fetched `origin/main`, `81e7718d04881db82a54183509d3c978061305ff`
(merged PR #8). Before edits, the Debian core/CLI tests and synthetic demo
passed. The host lacks `libsqlite3-dev`; the full pinned Alire baseline passed
in an isolated Debian 13 x86-64 container (build, core, Alpaca, storage, sync,
web and HTTPS). All qualification used synthetic inputs, not operator files.

## Baseline inventory and selected boundary

| Baseline helper | Responsibility | Replacement |
| --- | --- | --- |
| `dataset_fs.c` | Resolve existing parents; reject checkouts, dangling aliases and invalid missing suffixes | Shared Ada walk and validation over native `lstat`/`realpath`, using `Ada.Directories.Current_Directory` |
| `dataset_fs.c` | Private parent creation and unique private staging | Native `mkdir`/`mkdtemp` with owner-only modes, shared Ada API; archive names and lifetime remain in Alpaca |
| `dataset_fs.c` | Publish atomically without replacement | Linux `renameat2(RENAME_NOREPLACE)`, no fallback |
| `storage_fs.c` | Absolute parent resolution, lexical/resolved checkout exclusion | Same shared Ada walk, without creating directories |
| `storage_fs.c` | Owner, mode, type, symlink and hard-link checks | Reduced `lstat` metadata plus effective-user comparison in C; private-directory and regular-file decisions in Ada |
| `storage_fs.c` | Reserve new private files, validate collision | Shared exclusive native open/fchmod/close, with collision revalidation in SQLite's Ada file policy |
| `storage_fs.c` | Sidecars, WAL signature, preservation of POSIX locks | SQLite-specific Ada sidecar policy and small, isolated native header check |

`Ada.Directories` is also used for name decomposition and controlled-tree
cleanup; `Ada.Streams.Stream_IO` still writes binary response, CSV and manifest
bytes. Neither is used to probe SQLite headers. See the [filesystem guide](../filesystem.md)
for the path tightening, trust assumptions, locking and resource ownership.

## Capability matrix

**T** tested with a compiled probe or dedicated regression; **S** supported
by public API/source inspection; **–** unsupported for the required semantics;
**X** requires a native extension for the full guarantee. Caveats identify
partial results. All versions below are exact; only the first and last columns
are used in production.

| Operation | Ada / GNAT 14.2.1 | GNATCOLL 26.0.0 | UtilAda 2.9.0 | Florist Blady 6.1.0 | Selected |
| --- | --- | --- | --- | --- | --- |
| Strict canonical path | **T** resolves existing alias, **–** `Normalize_Pathname` also accepts missing/`..` | **–** strict canonical API in assessed OS packages; `Stat` normalizes relative path first | **T** `Util.Files.Realpath`, rejects nonexistent traversal | **–** in assessed POSIX API | **T** `realpath` for links |
| Resolve actual existing parents for missing destinations | **X**, normalization alone not sufficient | **X** | **S** primitives; policy required | **X** strict canonical resolution missing | **T** Ada component walk |
| Dangling symlink and non-following attributes | **T** `Is_Symbolic_Link`; **–** full no-follow metadata | **T** `OS.Stat(..., Follow_Symlinks => False)`, `OS.Libc.Stat.Lstat` for native fields | **T** `Sys_Lstat` | **T** `Get_Link_Status` | **T** reduced `lstat` result |
| Effective UID / file ownership | **–** | **T** owner via `Libc.Stat`, **X** effective UID | **T** owner via `Stat_Type`, **X** effective UID | **T** `Owner_Of`, `Get_Effective_User_ID` | **T** effective-owner check |
| File type and hard-link count | **S** `Kind` (follows links), **–** count | **T** type and native link count | **T** native mode and link count | **T** type and `Link_Count_Of` | **T** type and single-link check |
| Unix permission bits | **–** exact bits | **T** via `Libc.Stat.Mode`, not high-level attributes | **T** native mode | **T** permission set | **T** access bits for both policies |
| Private directory creation | **T** default create, **X** private mode (observed `0777`) | **T** `Libc.Mkdir`, not `FSUtil.Create_Directory` (observed `0766`) | **X** no public mode-aware `mkdir` in inspected Linux API | **T** `POSIX.Files.Create_Directory` | **T** `mkdir` at `0700`, restore owner access if masked |
| Restricted exclusive create | **T** exclusive GNAT create, **X** chosen mode (observed `0666`) | **T** `Libc.Open` with `O_EXCL`/`O_CLOEXEC` and mode; **X** exact fchmod path | **T** `Sys_Open` and `Sys_Fchmod`; **X** public no-follow flag | **T** `Open_Or_Create` with `Exclusive` and `Change_Permissions`; close-on-exec is separate | **T** exact mode, all flags atomic at open |
| Unique private temporary **directory** | **X** temp file facilities not sufficient | **X** | **X** | **X** | **T** `mkdtemp` |
| Atomic rename with no replacement | **X** GNAT rename replaced empty directory | **X** | **X** `Util.Files.Rename` replaced empty directory | **X** `POSIX.Files.Rename` replaced empty directory | **T** no-replace rename: empty, populated and six contenders |
| Safe descriptor ownership | **T** explicit close; `Stream_IO` not a lock-safe header probe | **T** explicit `FS.Close`, which discards close status | **T** caller closes and checks status | **T** caller closes, POSIX exception on failure | **T** no FD escapes reservation or child |
| Isolated SQLite header inspection | **X** ordinary I/O is unsafe in parent | **X** | **X** | **X** no qualified async-signal-safe child path in Ada | **T** fork/pread/waitpid, lock oracle and WAL rejection |
| Structured errors for safety decisions | **–** predicates collapse failures; Ada I/O exceptions are not errno | **T** `Libc.Errno`; high-level `Stat.Exists` collapses missing and inaccessible | **T** `Errno` for native calls | **T** `POSIX_Error` and `Get_Error_Code` | **T** missing, collision, unsafe and unavailable distinct; sanitized adapter errors |

## Candidate decisions and evidence

- **Standard Ada / GNAT**: keep the existing runtime, including ordinary
  directory operations and stream I/O. `Normalize_Pathname` is useful for
  normalization, not path validation. `Create_New_File` is exclusive but
  does not let the caller set Unix permission bits. Probe confirmed binary
  data including NUL and ordinary owned-tree cleanup; `Delete_Tree` is not
  claimed to clean arbitrary trees containing symlinks.
- **GNATCOLL**: `gnatcoll=26.0.0` ([upstream tag][gnatcoll],
  `gnatcoll_minimal=26.0.0`, GPL-3.0-or-later with GCC exception 3.1).
  `GNATCOLL.OS.FS`, `.FSUtil`, `.Stat`, `.Libc`, and `.Libc.Stat` are visible
  to normal consumers of `gnatcoll_core.gpr` on Linux. The probe compiled
  both levels without using private children. The low-level packages provide
  useful POSIX metadata and flags, but not the complete creation, identity,
  resolution and publication contract. Taking core plus minimal just for
  these calls would still leave native extensions. Build needs GNAT ≥14,
  GPRbuild, a C toolchain and libc development headers (no additional system
  library selected for this probe).
- **UtilAda**: `utilada=2.9.0` ([`bd635f55`][utilada], Apache-2.0).
  `Util.Files`, `Util.Systems.OS`, `.Constants`, and `.Types` are public from
  `utilada_base.gpr`. The Linux LP64 `Stat_Type` ABI and errno distinctions
  were tested. Unlike the private curl APIs in INFRA-001, these are usable by
  a normal client. The default still fails on GNAT 14.2.1 (`To_Duration_64`
  and `To_Ada_Time_64` missing); `UTIL_TIME_64=no` builds without source
  changes. The native Linux/glibc build needs no curl for this probe. Strict
  `Realpath` and descriptor operations do not remove the remaining helpers,
  so no dependency or scenario override was added to production.
- **Florist**: `florist_blady=6.1.0` ([`05ac0091`][florist], Alire reports
  GPL-3.0-only; provides `florist=22.0.0`). Public `POSIX.Files`,
  `POSIX.File_Status`, `.IO`, `.Permissions`, and `.Process_Identification`
  compiled normally via `lib_florist.gpr`. Linux build uses shell configure,
  `make gen`, C/glibc/pthread headers, GNAT and GPRbuild. No upstream patch
  was needed. Good typed metadata and ownership support, but the native
  creation flags and strict resolution, atomic no-replace, and minimal fork
  child still need attention. A broad POSIX dependency is not justified.

The retained C uses POSIX/glibc calls for strict inspection, resolution and
creation, and Linux-specific `renameat2` for publication. The wait/reap
boundary stays in SQLite. No native pointers, stat ABI or open descriptors
are exposed to application code. The provider/storage public specs, schema,
archive format, and Sparrow SQLite **1.0.0** dependency are unchanged.

## Reproduce the probes

Use the README compiler setup and prerequisites, including a C compiler, Git,
unzip, Python and make. Run as an unprivileged user. From the repository root:

```sh
set -eu
probes="$PWD/filesystem/tests/probes"
scratch=$(mktemp -d /tmp/market-fs-qualification.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
alr exec -- gprbuild --version  # Verify the configured toolchain first.
cp -R "$probes/standard" "$scratch/standard"
alr exec -- gprbuild -p -P "$scratch/standard/probe.gpr"
python3 "$probes/check.py" standard "$scratch/standard/obj/probe"
cd "$scratch"
for candidate in gnatcoll utilada florist; do
  (
    case "$candidate" in
      gnatcoll) crate=gnatcoll; version=26.0.0 ;;
      utilada) crate=utilada; version=2.9.0 ;;
      florist) crate=florist_blady; version=6.1.0 ;;
    esac
    alr -n get --only "$crate=$version"
    cd "${crate}_${version}_"*
    alr -n toolchain --select --local gnat_native=14.2.1 gprbuild=25.0.1
    alr -n update
    cp -R "$probes/$candidate" fs-probe
    if [ "$candidate" = utilada ]; then
      if alr -n exec -- gprbuild -p -P fs-probe/probe.gpr; then
        echo 'Unexpected default UtilAda build success' >&2; exit 1
      fi
      export UTIL_TIME_64=no
    fi
    alr -n exec -- gprbuild -p -P fs-probe/probe.gpr
    python3 "$probes/check.py" "$candidate" fs-probe/obj/probe
  )
done
```

## Metrics

Physical production C lines (including blanks/comments): **413 → 292**
(filesystem and SQLite **234 → 113**; HTTPS unchanged at **179**).
Project-owned Ada-to-C entry points: **5 → 9** overall, **3 → 7** for filesystem
and SQLite. The former coarse entry points included application policy; the
new ones expose narrower private operations (six common, one SQLite header).

## Local verification

Alire **2.1.1**, GNAT Native **14.2.1** and GPRbuild **25.0.1** (verified
effective tool paths). The Debian 13 x86-64 container used glibc **2.41**,
SQLite **3.46.1**, libcurl **8.14.1** and OpenSSL **3.5.10**. Build output
was cleaned when switching between system and Alire compilers.

| Check | Result |
| --- | --- |
| Direct Debian `make test`, `make demo` | Pass: 43 core checks, CLI checks, four synthetic demo rows |
| `alr build`, `alr exec -- make test` | Pass |
| `alr exec -- make test-alpaca` (`TZ=America/New_York`) | Pass: 472 fake-transport checks, receipt, CLI and verifier |
| `alr exec -- make test-storage` | Pass: Sparrow binding, Ada API, independent SQLite and collector/importer tests |
| `alr exec -- make test-sync` (`TZ=America/New_York`) | Pass: 77 Ada checks, CLI and SQLite oracle |
| `alr exec -- make test-web`, `alr exec -- make test-https` | Pass: seven groups each, loopback only |
| `alr exec -- make test-filesystem` | Pass: paths, publication, storage and lock preservation; foreign-owner cases additionally passed as container root |
| Compiled candidate probes | Pass: standard/GNAT, GNATCOLL, UtilAda with the documented switch, Florist |
| `git diff --check` | Pass |

The Alire CI lane includes `test-filesystem`; the Debian core lane is unchanged.
Runtime tests use local synthetic files, fake transport or loopback; no
authenticated checks were performed.

[gnatcoll]: https://github.com/AdaCore/gnatcoll-core/tree/v26.0.0
[utilada]: https://github.com/stcarrez/ada-util/tree/bd635f55729b99ca1d2633fb487fe17f935e7d6b
[florist]: https://github.com/Blady-Com/florist/tree/05ac0091de3acdafb86681880dc1b88d478d2a1b