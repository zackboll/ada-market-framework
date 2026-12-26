#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Build, verify and measure the Ada API documentation (MARKET-DOC-001).

Subcommands (normally run through ``make``):

``tools``     verify GNATdoc and install the pinned, digest-checked enhancer
``build``     pristine GNATdoc output, then enhance and verify a copy
``check``     independent site, guide, scope, warning and reproducibility checks,
              and the outputs shown by the example guides
``coverage``  measure documentation coverage and apply the gap baseline
``inventory`` lexical inventory of every tracked Ada specification
``tokens``    show that Ada sources changed only in comments and layout
``guard``     reject documentation regressions against a base revision
``pages``     stage the verified site and its publication record for GitHub Pages
``live``      compare a live GitHub Pages site with the staged publication record
``source-pin`` candidate publication evidence: source-view evidence from the
              official pin utility and the authored guide contract, both
              checked independently; ``--adopt`` commits them to the tree

These scripts use only the Python standard library; the enhancer and its pinned
Markdown guide renderer run in an isolated virtual environment. All output goes
to ``build/docs``.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tomllib
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import ada_specs  # noqa: E402
import coverage  # noqa: E402
import guard  # noqa: E402
import guide_check  # noqa: E402
import pages  # noqa: E402
import site_check  # noqa: E402
import source_check  # noqa: E402

ROOT = HERE.parents[1]
OUT = ROOT / "build" / "docs"
TOOLS = OUT / "tools"
REPORTS = OUT / "reports"
CONFIG = "docs/gnatdoc/enhance.toml"
PUBLICATION_GPR = "docs/gnatdoc/market_api_docs.gpr"
COVERAGE_GPR = "docs/gnatdoc/market_api_coverage.gpr"
SCOPE = HERE / "api-scope.json"
TOOLCHAIN = HERE / "toolchain.json"
BASELINE = HERE / "coverage-baseline.txt"
GNATDOC_ARGS = ("--backend", "html", "--generate", "public", "--style", "leading", "--warnings")

WARNING = re.compile(r"^(?P<file>[^:\s]+):(?P<line>\d+):(?P<column>\d+): warning: (?P<message>.*)$")
UNDOCUMENTED = re.compile(
    r"^(?:(?P<kind>entity|parameter|component|enumeration literal) `(?P<name>[^`]+)`"
    r"|(?P<returned>return value)) is not documented$")
ENVIRONMENT = re.compile(r'^(?:object|library|library ALI) directory "[^"]+" not found$')
# GNATdoc 26.0.0 prints this trace for each package renaming and renders nothing for it.
PACKAGE_RENAMING = re.compile(
    r'^<PackageRenamingDecl \["(?P<name>[^"]+)"\] (?P<file>[^:\s]+):(?P<line>\d+):(?P<column>\d+)-\d+:\d+>$')
# The coverage root passes this list to Documentation'Excluded_Project_Files.
EXCLUDED_PROJECTS = "MARKET_DOCS_EXCLUDED_PROJECTS"
ALIRE_HINT = ("the documented libraries import Sparrow through alire.toml: run `alr -n build "
              "--stop-after=generation` once from the repository root, then `alr -n exec -- make "
              "{target}` (see docs/api-documentation.md#documentation-environment)")
DOTTED_EXCEPTION = re.compile(r"\s*--\s*@exception\s+(\w+(?:\.\w+)+)")
FATAL = re.compile(r"error:|fatal:|ignore file due to", re.I)
#: Source-view evidence written by ``source-pin --adopt`` for each schema
#: (MARKET-DOC-021A/B); the configuration names the one in use.
SOURCE_EVIDENCE = {1: "docs/gnatdoc/source-native.json", 2: "docs/gnatdoc/source-native-bodies.json"}


class DocsError(Exception):
    """A documentation build or verification failure."""


# -- small helpers ----------------------------------------------------------

def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tree_digest(files: dict[str, str]) -> str:
    return hashlib.sha256("".join(f"{k}\0{v}\n" for k, v in sorted(files.items())).encode()).hexdigest()


def remove(path: Path) -> None:
    """Delete an output directory, but only one owned by build/docs."""
    if path.is_symlink() or OUT.resolve() not in path.resolve().parents:
        raise DocsError(f"refusing to delete outside {OUT}: {path}")
    if path.exists():
        shutil.rmtree(path)


def write_json(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def git_identity() -> dict | None:
    def git(*args: str) -> str:
        return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, text=True,
                              check=True).stdout.strip()
    try:
        return {"commit": git("rev-parse", "HEAD"), "tree": git("rev-parse", "HEAD^{tree}"),
                "modified": bool(git("status", "--porcelain"))}
    except (OSError, subprocess.CalledProcessError):
        return None


# -- pinned tools -----------------------------------------------------------

def platform_key() -> str:
    return f"{sys.platform}-{platform.machine()}"


def gnatdoc_tool(requested: str) -> dict:
    """Locate GNATdoc and require the pinned release identity."""
    pin = load_json(TOOLCHAIN)["gnatdoc"]
    found = shutil.which(requested)
    if found is None:
        raise DocsError(f"GNATdoc not found ({requested!r}). Install {pin['alire_release']} "
                        "and pass GNATDOC=/path/to/gnatdoc; see docs/api-documentation.md.")
    path = Path(found).resolve()
    result = subprocess.run([str(path), "--version"], capture_output=True, text=True, timeout=60)
    version = (result.stdout + result.stderr).strip()   # 26.0.0 exits 1 here
    if version != pin["version_output"]:
        raise DocsError(f"{path} reports {version!r}; expected {pin['version_output']!r} "
                        f"({pin['alire_release']}). Pass GNATDOC=/path/to/that gnatdoc.")
    expected = pin["binary_sha256"].get(platform_key())
    if expected is None:
        raise DocsError(f"no qualified GNATdoc binary for platform {platform_key()}")
    actual = sha256(path)
    if actual != expected:
        raise DocsError(f"{path} has SHA-256 {actual}; the qualified {pin['alire_release']} "
                        f"binary for {platform_key()} is {expected}")
    return {"path": str(path), "version": version, "sha256": actual,
            "release": pin["alire_release"], "archive_sha256": pin["archive_sha256"]}


def acquire_wheel(pin: dict, override: str | None = "ENHANCER_WHEEL") -> Path:
    """Return the pinned wheel, downloaded or named by the ``override``
    environment variable, after checking its SHA-256 against the pin."""
    return acquire(pin["wheel_url"], pin["wheel_sha256"], pin["version"], override)


def acquire(url: str, digest: str, version: str, override: str | None) -> Path:
    """Return the release file at ``url``, downloaded or named by the
    ``override`` environment variable, after checking its SHA-256."""
    name = url.rsplit("/", 1)[1]
    supplied = os.environ.get(override) if override else None
    if supplied:
        wheel = Path(supplied).resolve()
        if wheel.name != name:
            raise DocsError(f"{override} must name {name}")
    else:
        wheel = TOOLS / "downloads" / name
        if not wheel.is_file():
            wheel.parent.mkdir(parents=True, exist_ok=True)
            partial = wheel.with_name(name + ".partial")
            print(f"docs: downloading {url}")
            with urllib.request.urlopen(url, timeout=120) as response, \
                    partial.open("wb") as handle:
                shutil.copyfileobj(response, handle)
            partial.replace(wheel)
    actual = sha256(wheel)
    if actual != digest:
        if not supplied:
            wheel.unlink()
        raise DocsError(f"{wheel} has SHA-256 {actual}; the published v{version} "
                        f"digest is {digest}")
    return wheel


def enhancer_tool() -> dict:
    """Install the pinned enhancer wheel and the pinned wheels of its Markdown
    guide renderer (the enhancer's ``guides`` extra) into an isolated virtual
    environment, without resolving any other dependency."""
    pins = load_json(TOOLCHAIN)
    pin, renderer = pins["enhancer"], pins["guide_renderer"]
    digests = [pin["wheel_sha256"]] + [r["wheel_sha256"] for r in renderer]
    venv = TOOLS / f"enhancer-{pin['version']}"
    program = venv / "bin" / "gnatdoc-enhancer"
    stamp = venv / "verified-wheel.sha256"
    if not (program.is_file() and stamp.is_file()
            and stamp.read_text(encoding="utf-8").split() == digests):
        lines = [f"ada-gnatdoc-enhancer @ {acquire_wheel(pin).as_uri()} "
                 f"--hash=sha256:{pin['wheel_sha256']}"]
        lines += [f"{r['name']} @ {acquire_wheel(r, None).as_uri()} --hash=sha256:{r['wheel_sha256']}"
                  for r in renderer]
        remove(venv)
        subprocess.run([sys.executable, "-m", "venv", str(venv)], check=True)
        requirement = venv / "enhancer-requirement.txt"
        requirement.write_text("\n".join(lines) + "\n", encoding="utf-8")
        subprocess.run([str(venv / "bin" / "python"), "-I", "-m", "pip", "install", "--isolated",
                        "--disable-pip-version-check", "--no-input", "--no-deps", "--no-index",
                        "--only-binary=:all:", "--require-hashes", "-r", str(requirement)],
                       check=True)
        stamp.write_text("\n".join(digests) + "\n", encoding="utf-8")
    result = subprocess.run([str(program), "--version"], capture_output=True, text=True, timeout=60)
    if result.returncode != 0 or result.stdout.strip() != pin["version"]:
        raise DocsError(f"{program} is not ada-gnatdoc-enhancer {pin['version']}")
    return {"path": str(program), "version": pin["version"], "wheel_sha256": pin["wheel_sha256"],
            "wheel_url": pin["wheel_url"],
            "guide_renderer": [{k: r[k] for k in ("name", "version", "wheel_sha256")} for r in renderer]}


def pin_tool() -> Path:
    """Extract the enhancer's source-view pin utility, which the release ships
    only in its source distribution, after checking the archive and the
    script against toolchain.json. It runs in the enhancer's environment."""
    pin = load_json(TOOLCHAIN)["enhancer"]
    script = pin["pin_script"]
    target = TOOLS / f"pin-{pin['version']}" / Path(script["path"]).name
    if target.is_file() and sha256(target) == script["sha256"]:
        return target
    archive = acquire(pin["sdist_url"], pin["sdist_sha256"], pin["version"], "ENHANCER_SDIST")
    with tarfile.open(archive, "r:gz") as tar:
        try:
            member = tar.getmember(script["path"])
        except KeyError:
            raise DocsError(f"{archive.name} has no {script['path']}") from None
        handle = tar.extractfile(member) if member.isreg() else None
        if handle is None:
            raise DocsError(f"{script['path']} in {archive.name} is not a regular file")
        data = handle.read()
    if hashlib.sha256(data).hexdigest() != script["sha256"]:
        raise DocsError(f"{script['path']} in {archive.name} differs from the reviewed utility "
                        f"(SHA-256 {script['sha256']})")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(data)
    return target


# -- source browsing evidence (MARKET-DOC-021A/B, 022) ------------------------

def source_settings(text: str | None = None) -> source_check.Settings | None:
    try:
        return source_check.settings(tomllib.loads(
            text if text is not None else (ROOT / CONFIG).read_text(encoding="utf-8")))
    except ValueError as error:
        raise DocsError(f"{CONFIG}: {error}") from None


def source_directories() -> list[str]:
    return tomllib.loads((ROOT / CONFIG).read_text(encoding="utf-8"))["sources"]["directories"]


def source_evidence(native: Path | None = None) -> tuple[source_check.Settings | None, dict | None]:
    """The committed source-view evidence, checked against the eligible files
    of the tree and, given the pristine GNATdoc output, against it too."""
    setting = source_settings()
    if setting is None:
        return None, None
    data, problems = source_check.evidence_problems(ROOT, setting, source_directories())
    if data is not None and native is not None:
        problems += source_check.native_problems(native, data, setting.manifest)
    if problems:
        raise DocsError("source-view evidence does not match this tree:\n  " + "\n  ".join(problems)
                        + f"\n  The evidence authorizes publishing whole files; "
                        + source_check.PIN_HINT)
    return setting, data


def without_source_view(text: str) -> str:
    """The configuration text without its ``[source_view]`` table."""
    kept, skipping = [], False
    for line in text.splitlines(keepends=True):
        if line.strip().startswith("["):
            skipping = line.strip() == "[source_view]"
        if not skipping:
            kept.append(line)
    return "".join(kept).rstrip("\n") + "\n"


def with_source_view(text: str, schema: int, manifest: str, digest: str) -> str:
    return (without_source_view(text) + f"\n[source_view]\nschema_version = {schema}\n"
            f"mode = \"{source_check.MODES[schema]}\"\nnative_manifest = \"{manifest}\"\n"
            f"native_manifest_sha256 = \"{digest}\"\n")


def read_file(path: str) -> bytes | None:
    """Bytes of a repository file, or None; for the authored guide contract."""
    target = ROOT / path
    return target.read_bytes() if target.is_file() and not target.is_symlink() else None


def guide_settings(text: str | None = None) -> guide_check.Settings:
    try:
        return guide_check.settings(tomllib.loads(
            text if text is not None else (ROOT / CONFIG).read_text(encoding="utf-8")))
    except ValueError as error:
        raise DocsError(f"{CONFIG}: {error}") from None


def guide_evidence(native: Path | None = None) -> tuple[guide_check.Settings, dict]:
    """The committed authored contract, checked against the tree and, given
    the pristine GNATdoc output, against it too (MARKET-DOC-025)."""
    setting = guide_settings()
    data, problems = guide_check.load(read_file(setting.manifest), setting)
    if data is not None:
        problems = guide_check.input_problems(read_file, data)
        if native is not None:
            problems += guide_check.native_problems(native, data)
    if problems:
        raise DocsError("the authored guide evidence does not match this tree:\n  "
                        + "\n  ".join(problems) + "\n  The evidence authorizes publishing "
                        "exactly these bytes; " + guide_check.PIN_HINT)
    return setting, data


def evidence_changes(before: dict | None, after: dict) -> dict:
    """What a candidate changes relative to the committed evidence."""
    def entries(data: dict | None, kind: str) -> dict[str, str]:
        found = (data or {}).get(kind) or {}
        return {k: (v["sha256"] if isinstance(v, dict) else v) for k, v in found.items()}
    result = {}
    for kind in ("files", "sources", "bodies"):
        old, new = entries(before, kind), entries(after, kind)
        result[kind] = {"added": sorted(new.keys() - old.keys()),
                        "removed": sorted(old.keys() - new.keys()),
                        "changed": sorted(k for k in old.keys() & new.keys() if old[k] != new[k])}
    return result


# -- generation -------------------------------------------------------------

def run_gnatdoc(gnatdoc: str, project: str, api: Path, log: Path, extra: tuple[str, ...] = ()) -> str:
    if api.exists():
        raise DocsError(f"GNATdoc output directory already exists: {api}")
    api.parent.mkdir(parents=True, exist_ok=True)
    result = subprocess.run([gnatdoc, "-P", project, *extra, *GNATDOC_ARGS, "-O", str(api)], cwd=ROOT,
                            env=dict(os.environ, LC_ALL="C.UTF-8"), stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, timeout=900)
    log.parent.mkdir(parents=True, exist_ok=True)
    log.write_text(result.stdout, encoding="utf-8")
    fatal = [line for line in result.stdout.splitlines() if FATAL.search(line)]
    if result.returncode != 0 or fatal or not (api / "index.html").is_file():
        shown = fatal or result.stdout.splitlines()[-10:]
        if any("missing dependencies" in line for line in fatal):
            shown.append("(the Ada runtime was not found: put the GNAT `gcc` driver on PATH)")
        raise DocsError(f"GNATdoc failed with status {result.returncode}"
                        f"{'' if (api / 'index.html').is_file() else ' and no index.html'}; "
                        f"see {log.relative_to(ROOT)}:\n    " + "\n    ".join(shown[:20]))
    return result.stdout


def run_enhancer(enhancer: str, site: Path) -> dict:
    counts = {}
    for command in ("enhance", "verify"):
        result = subprocess.run([enhancer, command, "--source-root", str(ROOT), "--config", CONFIG,
                                 "--site", str(site)], cwd=ROOT, capture_output=True, text=True,
                                timeout=900)
        if result.returncode != 0:
            raise DocsError(f"gnatdoc-enhancer {command} failed: "
                            f"{(result.stderr or result.stdout).strip()}")
        counts[command] = json.loads(result.stdout)
    return counts


def produce(prefix: Path, label: str, gnatdoc: str, enhancer: str) -> tuple[Path, Path, dict, str]:
    """Pristine GNATdoc output in ``prefix/native``; enhanced copy in ``prefix/site``."""
    native, site = prefix / "native", prefix / "site"
    remove(native)
    remove(site)
    log = run_gnatdoc(gnatdoc, PUBLICATION_GPR, native / "api", REPORTS / f"gnatdoc-{label}.log",
                      exclusion_argument(publication_exclusions()))
    # The enhancer refuses evidence that differs too; this names the files.
    source_evidence(native)
    guide_evidence(native)
    pristine = site_check.tree(native)
    shutil.copytree(native, site)
    counts = run_enhancer(enhancer, site)
    if site_check.tree(native) != pristine:
        raise DocsError("pristine GNATdoc output changed during enhancement")
    return native, site, counts, log


# -- scope and inventory ----------------------------------------------------

def tracked_files(pattern: str) -> list[str]:
    """Tracked files matching a Git pathspec. Outside a Git checkout, a glob;
    a pattern without ``/`` then searches every directory, as Git does."""
    try:
        listed = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z", "--", pattern],
                                capture_output=True, check=True).stdout.decode().split("\0")
        return sorted(p for p in listed if p)
    except (OSError, subprocess.CalledProcessError):
        skip = ("build", "alire", "node_modules", ".git")
        found = ROOT.rglob(pattern) if "/" not in pattern else ROOT.glob(pattern)
        return sorted(p.relative_to(ROOT).as_posix() for p in found
                      if not set(p.relative_to(ROOT).parts) & set(skip))


def tracked_specs() -> list[str]:
    return tracked_files("*.ads")


def tracked_bodies() -> list[str]:
    return tracked_files("*.adb")


def scope_projects() -> list[dict]:
    return load_json(SCOPE)["projects"]


def project_for(spec: str, projects: list[dict]) -> dict | None:
    directory = spec.rsplit("/", 1)[0]
    owners = [p for p in projects if directory in p["source_dirs"]]
    if len(owners) > 1:
        raise DocsError(f"{spec} belongs to several classified projects")
    return owners[0] if owners else None


def exclusion_for(spec: str) -> str | None:
    for rule in load_json(SCOPE)["excluded"]:
        if re.fullmatch(rule["pattern"], spec):
            return rule["reason"]
    return None


def scan_dirs(directories) -> dict[str, ada_specs.Unit]:
    units = {}
    for directory in directories:
        for path in sorted((ROOT / directory).glob("*.ads")):
            unit = ada_specs.scan(path, ROOT)
            units[unit.path] = unit
    return units


def projects_with(publication: set[str]) -> list[dict]:
    return [p for p in scope_projects() if p["publication"] in publication]


def gpr_imports(path: Path) -> list[str]:
    """File names of the projects that a project file imports or extends."""
    text = re.sub(r"--.*", "", path.read_text(encoding="utf-8"))
    clauses = re.findall(r'\bwith\s+("[^;]*);|\bextends\s+(?:all\s+)?("[^"]+")', text, re.I)
    names = [name for clause in clauses for part in clause for name in re.findall(r'"([^"]+)"', part)]
    return [name if name.lower().endswith(".gpr") else name + ".gpr" for name in names]


def gpr_withs(project: str) -> set[str]:
    path = ROOT / project
    return {(path.parent / item).resolve().relative_to(ROOT).as_posix() for item in gpr_imports(path)}


def project_closure(project: str, search_path: str | None = None) -> tuple[list[Path], list[str]]:
    """Project files ``project`` imports, directly or not, and the imports not found.

    Like GPR, an import is looked up beside its importer, then in each
    ``search_path`` directory (default: ``GPR_PROJECT_PATH``)."""
    if search_path is None:
        search_path = os.environ.get("GPR_PROJECT_PATH", "")
    search = [Path(d) for d in search_path.split(os.pathsep) if d]
    root = (ROOT / project).resolve()
    seen, missing, queue = {root}, set(), [root]
    while queue:
        current = queue.pop()
        for name in gpr_imports(current):
            found = next((c.resolve() for c in (d / name for d in (current.parent, *search))
                          if c.is_file()), None)
            if found is None:
                missing.add(f"{current.name} imports {name}")
            elif found not in seen:
                seen.add(found)
                queue.append(found)
    return sorted(seen), sorted(missing)


def closure_exclusions(root_gpr: str, publication: set[str], target: str) -> list[Path]:
    """Projects in the closure of ``root_gpr`` that GNATdoc must not document.

    These are the Alire dependencies (Sparrow) and the repository projects
    outside the ``publication`` states that documented ones import. GNATdoc
    rejects an excluded project outside the closure, so the list is computed
    rather than written down."""
    closure, missing = project_closure(root_gpr)
    if missing:
        raise DocsError(f"cannot resolve the projects {root_gpr} imports "
                        f"({'; '.join(missing)}): {ALIRE_HINT.format(target=target)}")
    keep = {(ROOT / p["gpr"]).resolve() for p in projects_with(publication)}
    keep |= {(ROOT / COVERAGE_GPR).resolve(), (ROOT / PUBLICATION_GPR).resolve()}
    excluded = [p for p in closure if p not in keep]
    for path in excluded:
        if "," in str(path):
            raise DocsError(f"a project path cannot contain a comma: {path}")
    return excluded


def coverage_exclusions() -> list[Path]:
    """Projects in the coverage closure whose packages are not measured."""
    return closure_exclusions(COVERAGE_GPR, {"published", "measured"}, "docs-coverage")


def publication_exclusions() -> list[Path]:
    """Projects that published libraries import but the site must not show:
    Sparrow, internal components and unpublished libraries (MARKET-DOC-019)."""
    return closure_exclusions(PUBLICATION_GPR, {"published"}, "docs-check")


def exclusion_argument(excluded: list[Path]) -> tuple[str, str]:
    return "-X", f"{EXCLUDED_PROJECTS}={','.join(str(p) for p in excluded)}"


def project_names(paths: list[Path]) -> list[str]:
    """Excluded projects as reports name them, without host paths: the
    repository path, or the file name of an Alire dependency."""
    own = {(ROOT / p["gpr"]).resolve(): p["gpr"] for p in scope_projects()}
    return sorted(own.get(p) or f"{p.name} (Alire dependency)" for p in paths)


def dependency_problems(scope: dict) -> list[str]:
    """Every import that leaves the published projects must be recorded, with
    its importers and a reason, in ``publication_dependencies``: an Alire
    project or a repository project that is not published. Needs no Alire
    environment, so ``test-docs`` checks it too."""
    published = {(ROOT / p["gpr"]).resolve() for p in scope["projects"]
                 if p["publication"] == "published"} | {(ROOT / PUBLICATION_GPR).resolve()}
    closure, missing = project_closure(PUBLICATION_GPR, search_path="")
    needed: dict[str, set[str]] = {}
    for item in missing:
        importer, name = item.split(" imports ", 1)
        needed.setdefault(name, set()).add(importer)
    for path in (p for p in closure if p.is_relative_to(ROOT)):
        for name in gpr_imports(path):
            target = (path.parent / name).resolve()
            if target in closure and target not in published and target.is_relative_to(ROOT):
                needed.setdefault(target.relative_to(ROOT).as_posix(), set()).add(path.name)
    recorded = scope.get("publication_dependencies", {})
    problems = []
    for name in sorted(needed.keys() | recorded.keys()):
        entry = recorded.get(name, {})
        importers = set(entry.get("importers", ()))
        problems += [f"publication_dependencies: {importer} imports {name}, which is not published "
                     "and not recorded for it" for importer in sorted(needed.get(name, set()) - importers)]
        problems += [f"publication_dependencies: {importer} does not import {name}"
                     for importer in sorted(importers - needed.get(name, set()))]
        if name in recorded and not (importers and str(entry.get("reason", "")).strip()):
            problems.append(f"publication_dependencies: {name} needs importers and a reason")
    return problems + [f"{PUBLICATION_GPR} imports a project outside the repository: {p.name}"
                       for p in closure if not p.is_relative_to(ROOT)]


def record_problems(scope: dict, key: str, found: list[str], what: str) -> list[str]:
    """Compare the declarations without a source link with the reviewed list
    ``key`` of api-scope.json. Both name each one by its identity
    (``source_check.identity``), which overloads never share, so a declaration
    cannot take the place of another one of the same name."""
    reviewed = scope.get(key, [])
    if not isinstance(reviewed, list) or not all(isinstance(entry, str) for entry in reviewed):
        return [f"{SCOPE.name} {key} must be a list of identities"]
    problems = [f"{SCOPE.name} {key} lists {name} {count} times"
                for name, count in sorted(Counter(reviewed).items()) if count > 1]
    problems += [f"{name}: {count} declarations share this identity"
                 for name, count in sorted(Counter(found).items()) if count > 1]
    problems += [f"{name} {what} and {SCOPE.name} does not list it in {key}"
                 for name in sorted(set(found) - set(reviewed))]
    return problems + [f"{SCOPE.name} {key}: {name} has that link now, has another reason to lack "
                       "it, or is not published" for name in sorted(set(reviewed) - set(found))]


def unlinked_problems(scope: dict, unlinked: list[list[str]]) -> list[str]:
    """Every other declaration without a specification link is reviewed."""
    return record_problems(scope, "unlinked_declarations", [
        identity for _, _, kind, identity in unlinked if kind not in source_check.UNLINKED_KINDS],
        "has no specification link")


def unresolved_problems(scope: dict, omissions: list[list]) -> list[str]:
    """Every operation whose body the enhancer could not match is reviewed,
    so a verified link cannot disappear with a plausible reason."""
    return record_problems(scope, "unresolved_body_links", [
        identity for *_, category, _, identity in omissions if category == source_check.UNRESOLVED],
        f"has no body link ({source_check.UNRESOLVED})")


def scope_problems() -> list[str]:
    """Keep the reviewed scope, the GPRs and the enhancer configuration aligned."""
    problems = []
    config = tomllib.loads((ROOT / CONFIG).read_text(encoding="utf-8"))
    published = projects_with({"published"})
    measured = projects_with({"measured"})
    directories = [d for p in published for d in p["source_dirs"]]
    if config["sources"]["directories"] != directories:
        problems.append(f"{CONFIG} directories {config['sources']['directories']} differ from "
                        f"the published scope {directories}")
    units = scan_dirs(directories)
    public = sorted(u.name for u in units.values() if not u.private_unit)
    if sorted(config["sources"]["packages"]) != public:
        problems.append(f"{CONFIG} packages differ from the public units of the published "
                        f"projects: {public}")
    if gpr_withs(PUBLICATION_GPR) != {p["gpr"] for p in published}:
        problems.append(f"{PUBLICATION_GPR} must import exactly the published projects")
    if gpr_withs(COVERAGE_GPR) != {PUBLICATION_GPR} | {p["gpr"] for p in measured}:
        problems.append(f"{COVERAGE_GPR} must import {PUBLICATION_GPR} and the measured projects")
    problems += dependency_problems(load_json(SCOPE))
    problems += [f"{p['gpr']} is published but is not a supported library ({p['support']})"
                 for p in published if p["support"] != "library"]
    listed = {p["gpr"] for p in scope_projects()}
    for gpr in tracked_files("gpr/*.gpr"):
        if gpr not in listed:
            problems.append(f"{gpr} is not classified in {SCOPE.relative_to(ROOT)}")
    for project in scope_projects():
        if (project["support"] == "library" and project["publication"] != "published"
                and not project.get("limitation")):
            problems.append(f"{project['gpr']}: an unpublished library must record the "
                            "limitation that blocks its publication")
        path = ROOT / project["gpr"]
        text = path.read_text(encoding="utf-8")
        source_dirs = re.search(r"\bfor\s+Source_Dirs\s+use\s*\(([^)]*)\)", text, re.I)
        listed_dirs = {(path.parent / item).resolve() for item in
                       re.findall(r'"([^"]+)"', source_dirs[1] if source_dirs else "")}
        for directory in project["source_dirs"]:
            if (ROOT / directory).resolve() not in listed_dirs:
                problems.append(f"{project['gpr']} does not list source directory {directory}")
    return problems


#: Documentation treatment of a public specification by support class and
#: publication state (docs/api-documentation.md#documentation-treatment).
TREATMENTS = {
    ("library", "published"): "published library API",
    ("library", "measured"): "library API awaiting publication",
    ("component", "measured"): "measured engineering interface",
    ("application", "excluded"): "application-internal interface",
}


def spec_treatment(row: dict) -> str:
    # An exclusion rule decides even inside a project: the compiled examples
    # of examples/ada/api_examples.gpr are examples, not application code.
    if row["support"] == "test" or row["excluded_reason"] is not None:
        return "test or example"
    if row["private_unit"]:
        return "private implementation unit"
    return TREATMENTS.get((row["support"], row["publication"]),
                          f"{row['support']}, {row['publication']}")


def body_treatment(row: dict, spec: dict | None) -> str:
    if row["support"] == "test" or row["excluded_reason"] is not None:
        return "test or example"
    if spec is not None:
        return "implementation"
    if row["kind"] == "subunit":
        return "subunit"
    return ("application entry point" if row["support"] == "application"
            else "subprogram without specification")


def inventory() -> tuple[dict, list[str]]:
    projects = scope_projects()
    rows, bodies, unclassified = [], [], []
    for spec in tracked_specs():
        project = project_for(spec, projects)
        excluded = exclusion_for(spec)
        if project is None and excluded is None:
            unclassified.append(spec)
            continue
        unit = ada_specs.scan(ROOT / spec, ROOT)
        visible = unit.visible
        rows.append({
            "file": spec, "unit": unit.name, "kind": unit.kind,
            "private_unit": unit.private_unit,
            "project": project["gpr"] if project else None,
            "support": project["support"] if project else "test",
            "publication": project["publication"] if project else "excluded",
            "excluded_reason": excluded,
            "visible": dict(Counter(d.category for d in visible)),
            "private_part": sum(1 for d in unit.declarations if not d.visible),
            "leading_comments": sum(1 for d in visible if d.leading_comment),
            "parameters": sum(len(d.parameters) for d in visible),
            "components": sum(len(d.components) + len(d.discriminants) for d in visible),
            "literals": sum(len(d.literals) for d in visible),
            "description": ("after package header" if unit.description_after_is else
                            "before package header" if unit.description_before else
                            "license header only" if unit.license_header else "none"),
            "internal_withs": sorted(w for w in unit.withs
                                     if w.split(".")[0] in ("Market", "Alpaca")),
        })
        rows[-1]["treatment"] = spec_treatment(rows[-1])
    specs = {r["unit"].lower(): r for r in rows}
    for path in tracked_bodies():
        project = project_for(path, projects)
        excluded = exclusion_for(path)
        if project is None and excluded is None:
            unclassified.append(path)
            continue
        try:
            body = ada_specs.scan_body((ROOT / path).read_text(encoding="utf-8"), path)
        except ada_specs.SpecError as error:
            raise DocsError(str(error)) from error
        # A subunit implements part of its parent's body.
        name = body.name.lower()
        if body.kind == "subunit":
            name = name.rsplit(".", 1)[0]
            while "." in name and name not in specs:
                name = name.rsplit(".", 1)[0]
        spec = specs.get(name)
        bodies.append({
            "file": path, "unit": body.name, "kind": body.kind,
            "specification": spec["file"] if spec else None,
            "project": project["gpr"] if project else None,
            "support": project["support"] if project else "test",
            "publication": project["publication"] if project else "excluded",
            "excluded_reason": excluded,
            "code_lines": body.code_lines, "comment_lines": body.comment_lines,
        })
        bodies[-1]["treatment"] = body_treatment(bodies[-1], spec)
    return ({"schema_version": 1, "source": git_identity(), "units": rows, "bodies": bodies},
            unclassified)


def inventory_markdown(data: dict) -> str:
    categories = ("type", "subtype", "constant", "exception", "subprogram", "instantiation",
                  "renaming")
    lines = ["| Unit | Project | Support | Publication | Private unit | " +
             " | ".join(c.title() + "s" for c in categories) +
             " | Private-part decls | Leading comments | Package description | Treatment |",
             "| --- " * (9 + len(categories)) + "|"]
    order = {"library": 0, "component": 1, "application": 2}
    for row in sorted(data["units"], key=lambda r: (order.get(r["support"], 3), r["project"] or "",
                                                      r["unit"])):
        project = (row["project"].removeprefix("gpr/") if row["project"]
                   else f"– ({row['excluded_reason']})")
        lines.append(f"| `{row['unit']}` | {project} | {row['support']} | {row['publication']} | "
                     f"{'yes' if row['private_unit'] else 'no'} | " +
                     " | ".join(str(row["visible"].get(c, 0)) for c in categories) +
                     f" | {row['private_part']} | {row['leading_comments']} | {row['description']} "
                     f"| {row['treatment']} |")
    lines += ["", "| Body | Unit | Kind | Specification | Project | Treatment | Code lines "
              "| Comment lines |", "| --- " * 8 + "|"]
    for row in sorted(data["bodies"], key=lambda r: (order.get(r["support"], 3),
                                                     r["project"] or "", r["file"])):
        project = (row["project"].removeprefix("gpr/") if row["project"]
                   else f"– ({row['excluded_reason']})")
        lines.append(f"| `{row['file']}` | `{row['unit']}` | {row['kind']} | "
                     f"{'`' + row['specification'] + '`' if row['specification'] else '–'} | "
                     f"{project} | {row['treatment']} | {row['code_lines']} | "
                     f"{row['comment_lines']} |")
    lines += ["", "| Treatment | Specifications | Bodies |", "| --- | --- | --- |"]
    counts = Counter(("spec", r["treatment"]) for r in data["units"])
    counts.update(("body", r["treatment"]) for r in data["bodies"])
    for treatment in sorted({t for _, t in counts}):
        lines.append(f"| {treatment} | {counts[('spec', treatment)]} | "
                     f"{counts[('body', treatment)]} |")
    return "\n".join(lines) + "\n"


# -- warnings ---------------------------------------------------------------

def classify_warnings(log: str, units: dict[str, ada_specs.Unit]) -> tuple[Counter, Counter, list]:
    """Split GNATdoc diagnostics by visibility. Unknown shapes are returned."""
    by_name = {}
    for unit in units.values():
        base = unit.path.rsplit("/", 1)[-1]
        if base in by_name:
            raise DocsError(f"ambiguous source file name in GNATdoc diagnostics: {base}")
        by_name[base] = unit
    classes, public, unknown = Counter(), Counter(), []
    for line in log.splitlines():
        if not line.strip():
            continue
        renaming = PACKAGE_RENAMING.match(line)
        if renaming is not None:
            unit = by_name.get(renaming["file"])
            if unit is not None and any(d.kind == "package renaming" and d.name == renaming["name"]
                                        and d.line == int(renaming["line"]) for d in unit.visible):
                classes["package renaming (not rendered)"] += 1
            else:
                unknown.append(line)
            continue
        match = WARNING.match(line)
        if match is None:
            unknown.append(line)
            continue
        message, number = match["message"], int(match["line"])
        if match["file"].endswith(".gpr"):
            if ENVIRONMENT.match(message):
                classes["project environment"] += 1
            else:
                unknown.append(line)
            continue
        undocumented = UNDOCUMENTED.match(message)
        unit = by_name.get(match["file"])
        if undocumented is None or unit is None:
            unknown.append(line)
            continue
        if unit.private_unit:
            classes["private unit"] += 1
            continue
        if unit.private_line is not None and number > unit.private_line:
            classes["private part"] += 1
            continue
        classes["public"] += 1
        if undocumented["returned"]:
            owners = [d for d in unit.visible if d.line == number and d.column == int(match["column"])]
            if len(owners) != 1:
                unknown.append(line)
                continue
            key = ("return value", owners[0].name)
        else:
            kind = {"entity": "entity", "parameter": "parameter", "component": "component",
                    "enumeration literal": "literal"}[undocumented["kind"]]
            key = (kind, undocumented["name"])
        public[(unit.name, key[0], key[1].lower())] += 1
    return classes, public, unknown


def rendered_declarations(unit: ada_specs.Unit) -> list[ada_specs.Declaration]:
    """Visible declarations that GNATdoc 26.0.0 renders: all but package renamings."""
    return [d for d in unit.visible if d.kind != "package renaming"]


def rendered_names(unit: ada_specs.Unit) -> list[str]:
    """Names a package page must show: rendered declarations and generic formals."""
    return [d.name for d in rendered_declarations(unit)] + list(unit.generic_formals)


def unrendered_problems(units: dict[str, ada_specs.Unit]) -> list[str]:
    """Rendered coverage cannot see package renamings, so require their comments lexically."""
    return [f"{unit.path}:{d.line}: package renaming {d.name} has no comment above it "
            "(GNATdoc 26.0.0 does not render package renamings, so this is checked lexically)"
            for unit in units.values() if not unit.private_unit
            for d in unit.visible if d.kind == "package renaming" and not d.leading_comment]


def exception_tag_problems(units: dict[str, ada_specs.Unit]) -> list[str]:
    """GNATdoc ends an exception name at its first period, so a selected name
    renders as its prefix ("Costs" for ``Costs.Invalid_Commission``)."""
    return [f"{unit.path}:{number}: `@exception {match[1]}` renders as \"{match[1].split('.')[0]}\"; "
            "write the simple name and its package in parentheses"
            for unit in units.values()
            for number, line in enumerate((ROOT / unit.path).read_text(encoding="utf-8").split("\n"), 1)
            if (match := DOTTED_EXCEPTION.match(line))]


# -- commands ---------------------------------------------------------------

def cmd_tools(args) -> None:
    gnatdoc = gnatdoc_tool(args.gnatdoc)
    enhancer = enhancer_tool()
    print(f"docs: GNATdoc {gnatdoc['version']} at {gnatdoc['path']} (sha256 {gnatdoc['sha256']})")
    print(f"docs: ada-gnatdoc-enhancer {enhancer['version']} (wheel sha256 {enhancer['wheel_sha256']})")
    for r in enhancer["guide_renderer"]:
        print(f"docs: guide renderer {r['name']} {r['version']} (wheel sha256 {r['wheel_sha256']})")


def cmd_build(args) -> None:
    gnatdoc = gnatdoc_tool(args.gnatdoc)
    enhancer = enhancer_tool()
    native, site, counts, log = produce(OUT, "publication", gnatdoc["path"], enhancer["path"])
    units = scan_dirs([d for p in projects_with({"published"}) for d in p["source_dirs"]])
    classes, _, unknown = classify_warnings(log, units)
    files = site_check.tree(site)
    write_json(REPORTS / "build.json", {
        "schema_version": 1, "source": git_identity(),
        "tools": {"gnatdoc": gnatdoc, "enhancer": enhancer, "python": platform.python_version()},
        "gnatdoc_arguments": list(GNATDOC_ARGS), "enhancer_counts": counts,
        "excluded_projects": project_names(publication_exclusions()),
        "gnatdoc_warnings": dict(classes), "unrecognized_gnatdoc_output": unknown,
        "native_sha256": tree_digest(site_check.tree(native)), "site_sha256": tree_digest(files),
        "site_files": files})
    print(f"docs: {counts['verify']['public_packages']} packages, {len(files)} files -> "
          f"{site.relative_to(ROOT)}/index.html")
    print(f"docs: GNATdoc warnings {dict(classes)}; report {REPORTS.relative_to(ROOT)}/build.json")


def cmd_check(args) -> None:
    site = OUT / "site"
    if not (site / "index.html").is_file():
        raise DocsError("no built site; run `alr -n exec -- make docs` first")
    problems = scope_problems()
    # The second build shares no output with the site under check and runs in
    # its own processes, so it proceeds while the pages are read.
    gnatdoc, enhancer = gnatdoc_tool(args.gnatdoc), enhancer_tool()
    worker = ThreadPoolExecutor(max_workers=1)
    regeneration = worker.submit(produce, OUT / "repro", "repro", gnatdoc["path"], enhancer["path"])
    worker.shutdown(wait=False)
    published = projects_with({"published"})
    units = scan_dirs([d for p in published for d in p["source_dirs"]])
    packages = {u.name for u in units.values() if not u.private_unit}
    every = {ada_specs.scan(ROOT / s, ROOT).name for s in tracked_specs()}
    scope = load_json(SCOPE)
    prefix = scope["guide_url_prefix"]
    guide_setting = guide_settings()
    authored, guide_problems = guide_check.load(read_file(guide_setting.manifest), guide_setting)
    problems += guide_problems
    guides: list[str] = []
    portal = set(guide_check.PORTAL_FILES)
    if authored is not None:
        problems += guide_check.input_problems(read_file, authored)
        problems += guide_check.native_problems(OUT / "native", authored)
        problems += guide_check.policy_problems(ROOT, authored, packages=packages,
                                                unpublished=scope.get("unpublished_guides", {}),
                                                attribution=prefix)
        guides = [g["id"] for g in authored["guides"]]
        if guide_setting.highlighting:
            portal.add(guide_check.EXAMPLE_CSS)
    setting, evidence, source_files = source_settings(), None, frozenset()
    if setting is not None:
        evidence, evidence_problems = source_check.evidence_problems(ROOT, setting,
                                                                     source_directories())
        problems += evidence_problems
        if evidence is not None:
            problems += source_check.native_problems(OUT / "native", evidence, setting.manifest)
            source_files = frozenset(source_check.expected_files(evidence, setting.schema))
    configured = {setting.manifest} if setting is not None else set()
    problems += [f"{path}: source-view evidence that {CONFIG} does not use; delete it"
                 for path in tracked_files("docs/gnatdoc/source-native*.json")
                 if path not in configured]
    site_problems, facts = site_check.check_site(
        site, packages=packages, guides=guides, portal_files=frozenset(portal),
        declarations={u.name: rendered_names(u) for u in units.values()},
        forbidden_packages=every - packages, external_prefix=prefix, repository=ROOT,
        source_files=source_files)
    problems += site_problems
    facts["source_view"] = setting.mode if setting is not None else "disabled"
    if authored is not None:
        page_problems, guide_facts = guide_check.page_problems(site, ROOT, authored, guide_setting)
        problems += page_problems
        facts.update(guide_facts.as_json())
    if setting is not None and evidence is not None:
        page_problems, source_facts = source_check.page_problems(site, ROOT, setting, evidence)
        problems += page_problems
        facts.update(source_facts.as_json())
        problems += unresolved_problems(scope, facts["source_operations_without_body_link"])
        problems += unlinked_problems(scope, facts["source_unlinked_declarations"])
    log = (REPORTS / "gnatdoc-publication.log").read_text(encoding="utf-8")
    classes, _, unknown = classify_warnings(log, units)
    problems += [f"unrecognized GNATdoc diagnostic: {line}" for line in unknown]
    problems += unrendered_problems(units)
    native2, site2, _, _ = regeneration.result()
    differences = []
    for first, second in ((OUT / "native", native2), (site, site2)):
        a, b = site_check.tree(first), site_check.tree(second)
        if a != b:
            changed = sorted(k for k in a.keys() | b.keys() if a.get(k) != b.get(k))
            differences.append(f"regeneration differs in {first.name}: {changed[:10]}")
    problems += differences
    facts.update({"gnatdoc_warnings": dict(classes), "reproducible": not differences,
                  "site_sha256": tree_digest(site_check.tree(site))})
    write_json(REPORTS / "check.json", {"schema_version": 1, "source": git_identity(),
                                        "problems": problems, "facts": facts})
    if problems:
        raise DocsError("documentation check failed:\n  " + "\n  ".join(problems))
    print(f"docs-check: {facts['package_pages']} packages, {facts['files']} files, "
          f"{facts['links_checked']} links and {facts['search_records']} search records verified; "
          "regeneration is byte-identical")
    if authored is not None:
        print(f"docs-check: {facts['guide_pages']} guides; "
              f"{facts['guide_highlighted_blocks']} highlighted Ada blocks "
              f"({facts['guide_highlighted_lines']} lines) identical to their fences; "
              f"{facts['guide_example_api_links']} example, {facts['guide_prose_api_links']} prose "
              f"and {facts['guide_entry_point_links']} entry-point links name their declarations")
    if setting is not None:
        print(f"docs-check: source browsing ({setting.mode}): {facts['source_pages']} source pages "
              f"({facts['source_lines']} lines) identical to their files; "
              f"{facts['source_package_links']} package, {facts['source_declaration_links']} "
              f"declaration and {facts['source_body_links']} body links confirmed; "
              f"{len(facts['source_unlinked_declarations'])} declarations and "
              f"{len(facts['source_operations_without_body_link'])} operations without a link "
              f"are listed in {(REPORTS / 'check.json').relative_to(ROOT)}")
        print("docs-check: operations without a body link: " + "; ".join(
            f"{count} {category}" for category, count in facts["source_body_omissions"].items()))


def coverage_markdown(measurement: coverage.Measurement) -> str:
    def cell(pair):
        return f"{pair[0]}/{pair[1]}" if pair[1] else "–"
    lines = ["| Package | Description | Types | Constants | Exceptions | Subprograms | "
             "Instantiations | Generic formals | Parameters | Return values | Components | Literals |",
             "| --- " * 12 + "|"]
    totals = {k: [0, 0] for k in coverage.CATEGORY_ORDER + coverage.ELEMENT_ORDER}
    for package, row in measurement.packages.items():
        cells = []
        for key in coverage.CATEGORY_ORDER:
            cells.append(cell(row["declarations"][key]))
            totals[key] = [a + b for a, b in zip(totals[key], row["declarations"][key])]
        for key in coverage.ELEMENT_ORDER:
            cells.append(cell(row["elements"][key]))
            totals[key] = [a + b for a, b in zip(totals[key], row["elements"][key])]
        lines.append(f"| `{package}` | {row['description']} | " + " | ".join(cells) + " |")
    present = sum(1 for r in measurement.packages.values() if r["description"] == "present")
    lines.append(f"| **Total** | {present}/{len(measurement.packages)} present | " +
                 " | ".join(cell(totals[k]) for k in coverage.CATEGORY_ORDER + coverage.ELEMENT_ORDER) + " |")
    return "\n".join(lines) + "\n"


def cmd_coverage(args) -> None:
    gnatdoc = gnatdoc_tool(args.gnatdoc)
    target = OUT / "coverage"
    remove(target)
    excluded = coverage_exclusions()
    log = run_gnatdoc(gnatdoc["path"], COVERAGE_GPR, target / "api", REPORTS / "gnatdoc-coverage.log",
                      exclusion_argument(excluded))
    pages = coverage.read_site(target / "api")
    units = scan_dirs([d for p in projects_with({"published", "measured"}) for d in p["source_dirs"]])
    by_unit = {u.name: u for u in units.values()}
    problems = []
    expected = {u.name for u in units.values() if not u.private_unit}
    if set(pages) != expected:
        problems.append(f"measured packages differ from scope: {sorted(set(pages) ^ expected)}")
    for name, page in pages.items():
        unit = by_unit.get(name)
        if unit is not None:
            declarations = Counter(name.lower() for name in rendered_names(unit))
            if declarations != Counter(e.name.lower() for e in page.entries):
                problems.append(f"{name}: GNATdoc rendered declarations differ from the visible part and generic formals")
    problems += unrendered_problems(units) + exception_tag_problems(units)
    measurement = coverage.measure(pages)
    classes, public, unknown = classify_warnings(log, units)
    # The source pages show private parts, and docs-guard checks them only
    # lexically, so GNATdoc's own findings there must stay at zero.
    if classes["private part"]:
        problems.append(f"GNATdoc reports {classes['private part']} undocumented private-part items "
                        f"(see {(REPORTS / 'gnatdoc-coverage.log').relative_to(ROOT)})")
    problems += [f"unrecognized GNATdoc diagnostic: {line}" for line in unknown]
    if public != measurement.warnings_expected:
        problems.append("GNATdoc warnings and rendered documentation gaps disagree: "
                        f"{sorted((public - measurement.warnings_expected) + (measurement.warnings_expected - public))[:10]}")
    table = coverage_markdown(measurement)
    write_json(REPORTS / "coverage.json", {
        "schema_version": 1, "source": git_identity(), "gnatdoc": gnatdoc["version"],
        "excluded_projects": project_names(excluded),
        "packages": measurement.packages, "gaps": measurement.gaps,
        "gnatdoc_warnings": dict(classes), "problems": problems})
    (REPORTS / "coverage.md").write_text(table, encoding="utf-8")
    print(table, end="")
    print(f"docs-coverage: {len(measurement.gaps)} gaps; GNATdoc warnings {dict(classes)}")
    if problems:
        raise DocsError("coverage measurement is inconsistent:\n  " + "\n  ".join(problems))
    if args.write_baseline:
        previous = coverage.read_baseline(BASELINE) if BASELINE.is_file() else []
        added, removed = coverage.ratchet(measurement.gaps, previous)
        coverage.write_baseline(BASELINE, measurement.gaps)
        print(f"docs-coverage: wrote {len(measurement.gaps)} accepted gaps to "
              f"{BASELINE.relative_to(ROOT)} ({len(added)} added, {len(removed)} removed)")
        for package, count in sorted(Counter(g.split(" | ", 1)[0] for g in added).items()):
            print(f"    {count} added in {package}; each addition needs a reviewer-approved reason")
        return
    if not BASELINE.is_file():
        raise DocsError(f"missing {BASELINE.relative_to(ROOT)}; run `alr -n exec -- make "
                        "docs-coverage-baseline`")
    new, resolved = coverage.ratchet(measurement.gaps, coverage.read_baseline(BASELINE))
    messages = []
    if new:
        messages.append("new documentation gaps (document these declarations; see "
                        "docs/documentation-standard.md):\n    " + "\n    ".join(new))
    if resolved:
        messages.append("baseline entries that are no longer gaps (run `alr -n exec -- make "
                        "docs-coverage-baseline` and commit the shorter baseline):\n    " + "\n    ".join(resolved))
    if messages:
        raise DocsError("\n  ".join(messages))
    print(f"docs-coverage: no new gaps; baseline of {len(measurement.gaps)} accepted gaps is current")


def token_difference(before: str, after: str) -> str | None:
    """Describe the first code token difference, or None if there is none."""
    first, second = ada_specs.code_tokens(before), ada_specs.code_tokens(after)
    for index, (a, b) in enumerate(zip(first, second)):
        if (a.kind, a.text) != (b.kind, b.text):
            return f"token {index + 1}: {a.text!r} at line {a.line} became {b.text!r} at line {b.line}"
    if len(first) != len(second):
        extra = first[len(second)] if len(first) > len(second) else second[len(first)]
        return f"{len(first)} tokens became {len(second)} (first extra {extra.text!r} at line {extra.line})"
    return None


def cmd_tokens(args) -> None:
    """Prove that Ada sources differ from a base revision in comments and layout only."""
    def git(*command: str) -> str:
        return subprocess.run(["git", "-C", str(ROOT), *command], capture_output=True, text=True,
                              check=True).stdout
    base = git("rev-parse", "--verify", f"{args.base}^{{commit}}").strip()
    patterns = ("*.ads", "*.adb")
    problems, files = [], []
    for line in git("diff", "--name-status", "--no-renames", base, "--", *patterns).splitlines():
        status, path = line.split("\t", 1)
        if status != "M":
            problems.append(f"{path}: {'added' if status == 'A' else 'deleted' if status == 'D' else status}")
            continue
        before = git("show", f"{base}:{path}")
        after = (ROOT / path).read_text(encoding="utf-8")
        difference = token_difference(before, after)
        if difference:
            problems.append(f"{path}: {difference}")
        files.append({"file": path, "tokens": len(ada_specs.code_tokens(after)),
                      "identical_tokens": difference is None,
                      "comment_lines": [sum(1 for x in text.splitlines() if x.lstrip().startswith("--"))
                                        for text in (before, after)]})
    for path in git("ls-files", "--others", "--exclude-standard", "--", *patterns).splitlines():
        problems.append(f"{path}: untracked Ada source")
    write_json(REPORTS / "tokens.json", {"schema_version": 1, "base": base, "source": git_identity(),
                                         "files": files, "problems": problems})
    for item in files:
        print(f"docs-tokens: {item['file']}: {item['tokens']} code tokens unchanged; "
              f"comment lines {item['comment_lines'][0]} -> {item['comment_lines'][1]}"
              if item["identical_tokens"] else f"docs-tokens: {item['file']}: CODE CHANGED")
    if problems:
        raise DocsError("Ada sources differ from " + base[:12] + " in more than comments and "
                        "layout:\n  " + "\n  ".join(problems))
    print(f"docs-tokens: {len(files)} changed Ada files since {base[:12]}; only comments and "
          "layout changed")


def cmd_pages(args) -> None:
    """Stage the site that docs-check verified, with publication.json, for GitHub Pages."""
    site, staged = OUT / "site", OUT / "pages"
    for report in ("build.json", "check.json"):
        if not (REPORTS / report).is_file():
            raise DocsError(f"missing {report}; run `alr -n exec -- make docs-check` first")
    env = os.environ
    run = None
    if env.get("GITHUB_RUN_ID"):
        run = {"repository": env.get("GITHUB_REPOSITORY"), "workflow": env.get("GITHUB_WORKFLOW"),
               "event": env.get("GITHUB_EVENT_NAME"), "ref": env.get("GITHUB_REF"),
               "id": env["GITHUB_RUN_ID"], "attempt": env.get("GITHUB_RUN_ATTEMPT")}
    remove(staged)
    try:
        record = pages.stage(site, staged, load_json(REPORTS / "build.json"),
                             load_json(REPORTS / "check.json"), git_identity(), run,
                             allow_modified=args.allow_modified)
    except pages.PagesError as error:
        raise DocsError(str(error)) from None
    print(f"docs-pages: {len(record['files'])} verified files and {pages.RECORD} for "
          f"{record['source']['commit']} -> {staged.relative_to(ROOT)}")


def cmd_live(args) -> None:
    """Wait for the live site to serve exactly the staged publication."""
    record = Path(args.record)
    try:
        evidence = pages.verify_live(args.base_url, record.read_bytes(),
                                     args.nonce or str(os.getpid()), timeout=args.timeout)
    except pages.PagesError as error:
        if args.evidence:
            write_json(Path(args.evidence), {"schema_version": 1, "status": "failed",
                                             "base_url": args.base_url, "error": str(error)})
        raise DocsError(str(error)) from None
    if args.evidence:
        write_json(Path(args.evidence), evidence)
    print(f"docs-live: {args.base_url} serves {evidence['source']['commit']} "
          f"({evidence['urls_checked']} URLs byte-identical after {evidence['attempts']} attempts)")


def with_guide_digest(text: str, digest: str) -> str:
    """The configuration with the ``[guides]`` contract digest replaced."""
    updated, count = re.subn(r'(?m)^sha256 = "[0-9a-f]{64}"$', f'sha256 = "{digest}"', text)
    if count != 1:
        raise DocsError(f"{CONFIG}: expected one `sha256 = ...` line, in [guides]")
    return updated


def guide_candidate(native: Path, text: str) -> tuple[bytes, dict, dict | None]:
    """The authored contract with its generated fields recomputed from this
    tree and ``native``; the reviewed fields are kept from the committed one."""
    setting = guide_settings(text)
    raw = read_file(setting.manifest)
    try:
        committed = json.loads(raw) if raw is not None else None
    except ValueError as error:
        raise DocsError(f"{setting.manifest}: {error}") from None
    if not isinstance(committed, dict) or set(committed) != set(guide_check.ORDER):
        raise DocsError(f"{setting.manifest}: edit its guides, then regenerate; it must keep the "
                        f"fields {', '.join(guide_check.ORDER)}")
    try:
        data = guide_check.candidate(read_file, native, committed)
    except ValueError as error:
        raise DocsError(str(error)) from None
    serialized = guide_check.serialize(data)
    staged = guide_check.Settings(setting.manifest, hashlib.sha256(serialized).hexdigest(),
                                  setting.highlighting, setting.api_links)
    data, problems = guide_check.load(serialized, staged)
    if data is not None:
        problems = guide_check.input_problems(read_file, data) + \
            guide_check.native_problems(native, data)
    if problems:
        raise DocsError("the authored candidate fails its own recomputation:\n  "
                        + "\n  ".join(problems))
    return serialized, data, committed


def cmd_source_pin(args) -> None:
    """Generate candidate publication evidence from fresh pristine GNATdoc
    output: source-view evidence with the enhancer's official pin utility,
    and the authored guide contract's digests (MARKET-DOC-022, 025). Check
    both independently and report what they would change. ``--adopt`` then
    writes them and their digests into the tree for review; CI and
    publication never do."""
    if args.adopt and os.environ.get("GITHUB_ACTIONS"):
        raise DocsError("publication evidence is adopted by a developer and reviewed in a pull "
                        "request; CI and publication only verify it")
    text = (ROOT / CONFIG).read_text(encoding="utf-8")
    current = source_settings(text)
    schema = args.schema or (current.schema if current is not None else 1)
    manifest = (current.manifest if current is not None and current.schema == schema
                else SOURCE_EVIDENCE[schema])
    gnatdoc, enhancer, script = gnatdoc_tool(args.gnatdoc), enhancer_tool(), pin_tool()
    work = OUT / "source-pin"
    remove(work)
    native, candidate, plain = work / "native", work / "candidate.json", work / "enhance.toml"
    run_gnatdoc(gnatdoc["path"], PUBLICATION_GPR, native / "api", REPORTS / "gnatdoc-source-pin.log",
                exclusion_argument(publication_exclusions()))
    # The utility reads the configuration; for schema 2 it must not have [source_view].
    plain.write_text(without_source_view(text), encoding="utf-8")
    command = [str(Path(enhancer["path"]).with_name("python")), "-I", "-B", str(script),
               "--source-root", str(ROOT), "--config", plain.relative_to(ROOT).as_posix(),
               "--site", str(native), "--output", str(candidate), "--schema-version", str(schema)]
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=900)
    if result.returncode != 0:
        raise DocsError(f"pin_source_view.py failed: {(result.stderr or result.stdout).strip()}")
    raw = candidate.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if result.stdout.strip() != f'native_manifest_sha256 = "{digest}"':
        raise DocsError(f"pin_source_view.py printed {result.stdout.strip()!r}, not the candidate "
                        f"digest {digest}")
    # Recompute the candidate independently before anyone reviews it.
    setting = source_check.Settings(schema, source_check.MODES[schema], manifest, digest)
    staged = work / "tree"
    (staged / Path(manifest).parent).mkdir(parents=True)
    (staged / manifest).write_bytes(raw)
    data, problems = source_check.load_evidence(staged, setting)
    if data is not None:
        specs, bodies = source_check.eligible(ROOT, source_directories())
        problems += source_check.inventory_problems("specification", data["sources"], specs, schema, ROOT,
                                            manifest)
        if schema == 2:
            problems += source_check.inventory_problems("body", data["bodies"], bodies, 2, ROOT, manifest)
        problems += source_check.native_problems(native, data, manifest)
    if problems:
        raise DocsError("the official candidate disagrees with the independent recomputation:\n  "
                        + "\n  ".join(problems))
    authored_raw, authored, committed_guides = guide_candidate(native, text)
    authored_digest = hashlib.sha256(authored_raw).hexdigest()
    (work / "authored.json").write_bytes(authored_raw)
    guide_setting = guide_settings(text)
    committed = None
    if current is not None and current.schema == schema and (ROOT / manifest).is_file():
        committed = json.loads((ROOT / manifest).read_text(encoding="utf-8"))
    changes = evidence_changes(committed, data)
    guide_changes = guide_check.changes(committed_guides, authored)
    source_unchanged = current is not None and current.schema == schema and current.sha256 == digest
    guides_unchanged = guide_setting.sha256 == authored_digest
    write_json(REPORTS / "source-pin.json", {
        "schema_version": 2, "source": git_identity(), "evidence_schema": schema,
        "manifest": manifest, "candidate": candidate.relative_to(ROOT).as_posix(),
        "candidate_sha256": digest, "committed_sha256": current.sha256 if current else None,
        "unchanged": source_unchanged, "changes": changes,
        "guides": {"manifest": guide_setting.manifest,
                   "candidate": (work / "authored.json").relative_to(ROOT).as_posix(),
                   "candidate_sha256": authored_digest, "committed_sha256": guide_setting.sha256,
                   "unchanged": guides_unchanged, "changes": guide_changes},
        "tools": {"gnatdoc": gnatdoc["sha256"], "enhancer_wheel": enhancer["wheel_sha256"],
                  "pin_script": sha256(script)}})
    print(f"docs-source-pin: schema-{schema} candidate {candidate.relative_to(ROOT)} "
          f"(SHA-256 {digest}), independently recomputed")
    for kind, label in (("sources", "specifications"), ("bodies", "bodies"),
                        ("files", "pristine GNATdoc files")):
        for change in ("added", "removed", "changed"):
            if changes[kind][change]:
                print(f"docs-source-pin: {label} {change}: " + ", ".join(changes[kind][change]))
    print(f"docs-source-pin: guide candidate {(work / 'authored.json').relative_to(ROOT)} "
          f"(SHA-256 {authored_digest}), independently recomputed")
    for label, items in guide_changes.items():
        if items:
            print(f"docs-source-pin: {label}: " + ", ".join(items))
    if source_unchanged and guides_unchanged:
        print(f"docs-source-pin: identical to the committed {manifest} and "
              f"{guide_setting.manifest}; nothing to adopt")
        return
    if not args.adopt:
        print("docs-source-pin: review the files above (a newly authorized or changed source "
              "file is published whole; a guide input is published as rendered), then run `alr "
              f"-n exec -- make docs-source-pin-adopt` and commit {manifest}, {guide_setting.manifest} and "
              f"{CONFIG}")
        return
    if not source_unchanged:
        (ROOT / manifest).write_bytes(raw)
        text = with_source_view(text, schema, manifest, digest)
    if not guides_unchanged:
        (ROOT / guide_setting.manifest).write_bytes(authored_raw)
        text = with_guide_digest(text, authored_digest)
    (ROOT / CONFIG).write_text(text, encoding="utf-8")
    print(f"docs-source-pin: adopted into {manifest}, {guide_setting.manifest} and {CONFIG}; "
          "commit them and list the changes above in the pull request for independent review")


def cmd_guard(args) -> None:
    """Compare the working tree with a base revision (MARKET-DOC-011)."""
    try:
        report = guard.run(ROOT, args.base)
    except guard.GuardError as error:
        raise DocsError(str(error)) from None
    write_json(REPORTS / "guard.json", dict(report.as_json(), source=git_identity()))
    sections = (("new specifications", report.new_specs),
                ("new or changed declarations checked at source level (lexical comment "
                 "presence, not rendered coverage)", report.source_checked),
                ("historical gaps admitted with a newly measured package (justify in the PR)",
                 report.admissions),
                ("scope reductions recorded for owner approval", report.reductions),
                ("for review", report.review))
    print(f"docs-guard: comparing the working tree with {report.base[:12]} "
          f"(merge base of HEAD and {args.base})")
    for title, items in sections:
        if items:
            print(f"docs-guard: {title}:\n    " + "\n    ".join(items))
    if report.failures:
        raise DocsError("documentation regression check failed:\n  " + "\n  ".join(report.failures))
    print(f"docs-guard: no documentation regressions; {len(report.source_checked)} declarations "
          f"checked at source level, {len(report.admissions)} historical gaps admitted")


def cmd_inventory(args) -> None:
    data, unclassified = inventory()
    write_json(REPORTS / "inventory.json", data)
    markdown = inventory_markdown(data)
    (REPORTS / "inventory.md").write_text(markdown, encoding="utf-8")
    print(markdown, end="")
    if unclassified:
        raise DocsError("specifications or bodies missing from docs/gnatdoc/api-scope.json: " +
                        ", ".join(unclassified))
    print(f"docs-inventory: {len(data['units'])} specifications and {len(data['bodies'])} "
          "bodies classified")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--gnatdoc", default=os.environ.get("GNATDOC") or "gnatdoc",
                        help="GNATdoc executable (default: $GNATDOC or gnatdoc on PATH)")
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("tools", "build", "check", "inventory"):
        commands.add_parser(name)
    tokens = commands.add_parser("tokens", help="compare Ada code tokens with a base revision")
    tokens.add_argument("--base", required=True, help="git revision to compare with")
    check = commands.add_parser("guard", help="reject documentation regressions against a base")
    check.add_argument("--base", required=True,
                       help="git revision; the merge base of HEAD and it is compared")
    stage = commands.add_parser("pages", help="stage the verified site for GitHub Pages")
    stage.add_argument("--allow-modified", action="store_true",
                       help="stage a build of uncommitted changes (local preview only)")
    live = commands.add_parser("live", help="verify a live GitHub Pages publication")
    live.add_argument("--base-url", default=pages.PAGES_URL, help="published site URL ending in /")
    live.add_argument("--record", default=str(OUT / "pages" / pages.RECORD),
                      help="publication.json staged for this deployment")
    live.add_argument("--timeout", type=float, default=900, help="seconds to wait for propagation")
    live.add_argument("--nonce", help="cache-busting query value (default: process id)")
    live.add_argument("--evidence", help="write the result as JSON to this file")
    pin = commands.add_parser("source-pin", help="generate candidate source-view evidence")
    pin.add_argument("--schema", type=int, choices=(1, 2),
                     help="evidence schema (default: the configured one, else 1)")
    pin.add_argument("--adopt", action="store_true",
                     help="write the checked candidate and its digest into the tree")
    measure = commands.add_parser("coverage")
    measure.add_argument("--write-baseline", action="store_true",
                         help="replace the accepted gap baseline with the current gaps")
    args = parser.parse_args(argv)
    # Keep our messages ordered with the output of the tools we run.
    sys.stdout.reconfigure(line_buffering=True)
    try:
        {"tools": cmd_tools, "build": cmd_build, "check": cmd_check, "coverage": cmd_coverage,
         "inventory": cmd_inventory, "tokens": cmd_tokens, "guard": cmd_guard,
         "pages": cmd_pages, "live": cmd_live, "source-pin": cmd_source_pin}[args.command](args)
    except (DocsError, ada_specs.SpecError, coverage.NativeShapeError,
            subprocess.CalledProcessError) as error:
        print(f"docs: error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
