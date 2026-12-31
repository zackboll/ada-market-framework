#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Test one released ada-gnatdoc-enhancer against findings U13 and U14.

The fixtures beside this file are small Ada projects. ``--corpus`` also runs
this repository's published libraries together with ``market_optimization``,
the authentic case behind U13. The release is the one ``toolchain.json`` pins,
or the one a copy of that file names (``--toolchain``), so another release can
be tested without changing the pin. Nothing outside ``build/docs`` is written.

Findings are reported as ``reproduced`` (the recorded behavior), ``resolved``
(the expected result) or ``changed`` (anything else: a person must look). The
exit status is 0 when every control passes, whatever the state of the
findings, and 1 otherwise: without passing controls the states mean nothing.

Usage, from the repository root (``--corpus`` needs the Alire environment):
    python3 -B docs/gnatdoc/tests/upstream/qualify.py [--gnatdoc PATH]
        [--toolchain FILE] [--corpus]
GNATdoc is ``--gnatdoc``, ``$GNATDOC`` or the one on ``PATH``, and must be the pinned one.
"""
from __future__ import annotations

import argparse
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tomllib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1]))
import docs  # noqa: E402
import source_check  # noqa: E402

ROOT = docs.ROOT
MISMATCH = "public package inventory mismatch: ['{}']"
# Case: (public packages, finding or None for a control)
U13 = {"private_generic": (["Repro"], "U13"), "private_generic_split": (["Repro"], "U13"),
       "control_private_package": (["Repro"], None),
       "control_public_generic": (["Repro", "Repro.Hidden"], None),
       "control_private_with": (["Repro", "Repro.Hidden"], None)}
# What `Repro` alone has in every case: a body page, a body link, and links to
# the specification of the package, the type and the function.
LEAST = {"body_pages": 1, "body_operation_links": 1, "source_links": 3}
# The same with the public `Repro.Hidden`, which has as many declarations.
LEAST_BOTH = LEAST | {"source_links": 6, "source_pages": 2, "public_packages": 2}
SECTION = re.compile(r"<h4[^>]*>(.*?)</h4>((?:\s*<a class=\"view-source\".*?</a>)*)\s*"
                     r"<pre class=ada-code-snippet><code>(.*?)</code></pre>", re.S)
LINK = re.compile(r'href="([^"#]*)#L(\d+)">View (specification|body)<')


def text(markup: str) -> str:
    return " ".join(html.unescape(re.sub(r"<[^>]+>", "", markup)).split())


def tokens(code: str) -> list[str]:
    return re.findall(r'"[^"]*"|\w+|:=|[^\w\s]', code)


def callables(site: Path, source_root: Path) -> list[dict]:
    """Every documented function and procedure with its source links: None
    without a link, True if the one link names the start of the same
    declaration in the right file of the page's unit, and False otherwise."""
    found = []
    units = {p.name.removesuffix(".ads.html").lower().replace("-", ".")
             for p in (site / "api/source").rglob("*.ads.html")}
    for page in sorted((site / "api").glob("*.html")):
        markup = page.read_text(encoding="utf-8")
        heading = re.search(r"<h1>(.*?)</h1>", markup, re.S)
        package = text(heading[1]).lower() if heading else ""
        unit = package       # a nested package is written in the file of its unit
        while units and unit not in units and "." in unit:
            unit = unit.rpartition(".")[0]
        for name, links, code in SECTION.findall(markup):
            profile = tokens(text(code).removesuffix(";"))
            if profile[:1] not in (["function"], ["procedure"]):
                continue
            entry = {"name": text(name), "package": package, "profile": " ".join(profile),
                     "specification": None, "body": None}
            targets = LINK.findall(links)
            if len(targets) != links.count("<a "):
                entry |= {"specification": False, "body": False}     # an unknown kind of link
            else:
                for href, line, kind in targets:
                    entry[kind] = entry[kind] is None and starts(
                        source_root / href.removeprefix("source/").removesuffix(".html"),
                        int(line), kind, unit, profile)
            found.append(entry)
    return found


def starts(path: Path, line: int, kind: str, unit: str, profile: list[str]) -> bool:
    """The declaration starts on this very line of the unit's own file."""
    if path.suffix != {"specification": ".ads", "body": ".adb"}[kind] or not path.is_file():
        return False
    if path.stem.lower().replace("-", ".") != unit:
        return False
    rest = [re.sub(r"--.*", "", x) for x in path.read_text(encoding="utf-8").splitlines()[line - 1:]]
    start = tokens("\n".join(rest))[:len(profile)]
    return bool(rest and rest[0].strip()) and [t.lower() for t in start] == [t.lower() for t in profile]


def configuration(directories: list[str], packages: list[str], evidence: str = "") -> str:
    return f"""schema_version = 1
project = "Upstream qualification"
[gnatdoc]
version = "26.0.0"
[sources]
directories = {json.dumps(directories)}
packages = {json.dumps(packages)}
comment_style = "leading"
language_mode = "gnat2022"
[navigation]
mode = "packages"
[search]
schema_version = 1
mode = "documentation"
[presentation]
theme = true
syntax_highlighting = true
type_links = true
[guides]
mode = "none"
[security]
external_hosts = []
{evidence}"""


class Release:
    def __init__(self, gnatdoc: str):
        self.gnatdoc = docs.gnatdoc_tool(gnatdoc)["path"]
        tool = docs.enhancer_tool()
        self.version, self.program = tool["version"], Path(tool["path"])
        self.pin = docs.pin_tool()

    def enhance(self, root: Path, work: Path, native: Path, directories: list[str],
                packages: list[str], schemas: tuple = (1, 2)) -> dict:
        """Enhance and verify copies of the native pages: without source
        browsing, then with evidence of each schema. `site-2` has bodies."""
        config = work / "enhance.toml"
        relative = config.relative_to(root).as_posix()
        outcome = {}

        def run(name: str, *command) -> bool:
            result = subprocess.run([str(c) for c in command], cwd=root, capture_output=True, text=True,
                                    timeout=600)
            output = result.stdout if result.returncode == 0 else (result.stderr or result.stdout)
            (work / f"{name}.log").write_text(output, encoding="utf-8")
            outcome[name] = [result.returncode, "" if result.returncode == 0 else
                             (output.strip().splitlines() or ["no message"])[-1]]
            return result.returncode == 0

        common = ("--source-root", root, "--config", relative, "--site")
        for schema in ("plain", *schemas):
            config.write_text(configuration(directories, packages), encoding="utf-8")
            site = work / f"site-{schema}"
            if schema != "plain":
                evidence = work / f"evidence-{schema}.json"
                if not run(f"pin-{schema}", self.program.with_name("python"), "-I", "-B", self.pin, *common,
                           native, "--output", evidence, "--schema-version", str(schema)):
                    continue
                config.write_text(configuration(directories, packages, f"""[source_view]
schema_version = {schema}
mode = "{source_check.MODES[schema]}"
native_manifest = "{evidence.relative_to(root).as_posix()}"
native_manifest_sha256 = "{docs.sha256(evidence)}"
"""), encoding="utf-8")
            shutil.copytree(native, site)
            if run(f"enhance-{schema}", self.program, "enhance", *common, site):
                run(f"verify-{schema}", self.program, "verify", *common, site)
        outcome["steps"] = steps(schemas)
        if passed(outcome):
            manifest = json.loads((work / "site-2/api/presentation.json").read_text(encoding="utf-8"))
            outcome["counts"] = manifest["counts"]
            # Operators that the release inventories, with or without a link.
            outcome["inventoried_operators"] = [
                d["name"] for f in manifest["source_view"]["files"] for d in f["declarations"] if '"' in d["name"]]
        return outcome


def steps(schemas: tuple = (1, 2)) -> list[str]:
    return ["enhance-plain", "verify-plain",
            *(f"{step}-{schema}" for schema in schemas for step in ("pin", "enhance", "verify"))]


def passed(outcome: dict) -> bool:
    return all(outcome.get(step, [1])[0] == 0 for step in outcome["steps"])


def package_names(api: Path) -> list[str]:
    return sorted(text(re.search(r"<h1>(.*?)</h1>", page.read_text(encoding="utf-8"), re.S)[1])
                  for page in api.glob("*.html") if page.name != "index.html")


def mentions(site: Path, name: str) -> list[str]:
    """Where a site shows a unit: its page, the index, source pages or search
    records. The body of its parent may name it, so other pages are not read."""
    shown = [f"page {p}" for p in package_names(site / "api") if p.lower() == name.lower()]
    shown += [f"source {p.relative_to(site).as_posix()}"
              for p in site.rglob(name.lower().replace(".", "-") + ".ad?.html")]
    index = re.sub(r"<[^>]+>", " ", (site / "api/index.html").read_text(encoding="utf-8"))
    if re.search(rf"\b{re.escape(name)}\b", index, re.I):
        shown.append("index")
    records = json.loads((site / "api/gnatdoc-search-index.json").read_text(encoding="utf-8"))["records"]
    return shown + [f"search {r['name']}" for r in records
                    if f"{r['name']}.".lower().startswith(name.lower() + ".")]


def fixture(release: Release, out: Path, folders: list[Path], packages: list[str]) -> tuple[dict, Path]:
    work = out / folders[-1].name
    docs.remove(work)
    (work / "src").mkdir(parents=True)
    (work / "obj").mkdir()
    for folder in folders:
        for path in folder.glob("*.ad[sb]"):
            shutil.copyfile(path, work / "src" / path.name)
    (work / "repro.gpr").write_text(
        'project Repro is\n   for Source_Dirs use ("src");\n   for Object_Dir use "obj";\n'
        '   package Compiler is\n      for Default_Switches ("Ada") use ("-gnat2022", "-gnatwa", "-gnatwe");\n'
        "   end Compiler;\nend Repro;\n", encoding="utf-8")
    for command in (["gprbuild", "-q", "-c", "-P", "repro.gpr"],
                    [release.gnatdoc, "-P", "repro.gpr", *docs.GNATDOC_ARGS, "-O", "native/api"]):
        result = subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=300)
        if result.returncode != 0:
            raise docs.DocsError(f"{work.name}: {command[0]} failed: {result.stdout}{result.stderr}")
    outcome = {"native_pages": package_names(work / "native/api")}
    if outcome["native_pages"] != sorted(packages):
        raise docs.DocsError(f"{work.name}: GNATdoc rendered {outcome['native_pages']}")
    return outcome | release.enhance(work, work, work / "native", ["src"], packages), work


def destinations(site: Path) -> set[tuple]:
    """Every declaration with its line, and every body link, of a site."""
    files = json.loads((site / "api/presentation.json").read_text(encoding="utf-8"))["source_view"]["files"]
    found = set()
    for file in files:
        for d in file["declarations"]:
            found.add((file["package"], d["name"], d["line"]))
            if d.get("body_line"):
                found.add((file["package"], d["name"], d["line"], d["body_source"], d["body_line"]))
    return found


def private_state(outcome: dict, work: Path, unit: str, least: dict) -> str:
    """`resolved` needs every step to pass, no trace of the private unit in
    any site, and at least the published pages and links that `least` counts."""
    code, message = outcome["enhance-plain"]
    if code == 2 and message.endswith(MISMATCH.format(unit.lower())):
        return "reproduced"
    if not passed(outcome):
        return "changed"
    outcome["shown"] = [f"{site.name}: {m}" for site in sorted(work.glob("site-*")) for m in mentions(site, unit)]
    outcome["short"] = [k for k, n in least.items() if outcome["counts"].get(k, 0) < n]
    return "changed" if outcome["shown"] or outcome["short"] else "resolved"


def u13(release: Release, out: Path) -> dict:
    def one(case: str) -> dict:
        packages, finding = U13[case]
        outcome, work = fixture(release, out, [HERE / "u13/base", HERE / "u13" / case], packages)
        if finding:
            outcome["state"] = private_state(outcome, work, "Repro.Hidden", LEAST)
            return outcome
        public = "Repro.Hidden" in packages
        least = LEAST_BOTH if public else LEAST
        good = passed(outcome) and all(outcome["counts"].get(k, 0) >= n for k, n in least.items())
        if good:
            shown = mentions(work / "site-2", "Repro.Hidden")
            kinds = {m.split()[0] for m in shown}
            good = (kinds == {"index", "page", "source", "search"} and "search Repro.Hidden.Same" in shown
                    if public else not shown)
        outcome["state"] = "control passed" if good else "CONTROL FAILED"
        return outcome

    with ThreadPoolExecutor(3) as pool:
        return dict(zip(U13, pool.map(one, U13)))


def operator_state(entries: list[dict], inventoried: list[str] = ()) -> str:
    """`reproduced` means exactly the recorded behavior: no operator has a
    link, and the release does not inventory any. A wrong link, some links or
    a recorded omission is `changed`."""
    links = [entry[kind] for entry in entries for kind in ("specification", "body")]
    if links and all(link is True for link in links):
        return "resolved"
    return "reproduced" if links and not inventoried and all(link is None for link in links) else "changed"


def u14(release: Release, out: Path) -> dict:
    outcome, work = fixture(release, out, [HERE / "u14"], ["Repro"])
    entries = callables(work / "site-2", work) if passed(outcome) else []
    operators = [e for e in entries if e["name"].startswith('"')]
    named = [e for e in entries if e not in operators]
    good = len(operators) == 5 and len(named) == 2 and all(
        e["specification"] is True and e["body"] is True for e in named)
    outcome |= {"operators": operators, "named": named, "state": operator_state(operators, outcome.get("inventoried_operators", [])),
                "control": "control passed" if good else "CONTROL FAILED"}
    return outcome


def compare(before: set[tuple], after: set[tuple], added: int) -> tuple[str, list]:
    """Each destination of the control must be kept as it was, and each added
    package must bring declarations; at least one of them must have a body link."""
    lost, new = sorted(before - after), after - before
    old = {d[0] for d in before}
    gained = {d[0] for d in new if d[1] != d[0]} - old
    bodies = any(len(d) > 3 and d[1] != d[0] and d[0] not in old for d in new)
    return "changed" if lost or len(gained) != added or not bodies else "resolved", lost


def corpus(release: Release, out: Path) -> dict:
    """The published libraries, alone (control) and with market_optimization."""
    projects = [p for p in docs.scope_projects() if p["publication"] == "published"]
    optimization = next(p for p in docs.scope_projects() if p["gpr"] == "gpr/market_optimization.gpr")
    if optimization in projects:
        projects.remove(optimization)

    def one(label: str, chosen: list[dict]) -> dict:
        work = out / f"corpus-{label}"
        docs.remove(work)
        work.mkdir(parents=True)
        root = work / "root.gpr"
        root.write_text("".join(f'with "{os.path.relpath(ROOT / p["gpr"], work)}";\n' for p in chosen) +
                        "abstract project Root is\n   for Source_Dirs use ();\n   package Documentation is\n"
                        "      for Excluded_Project_Files use external_as_list "
                        f'("{docs.EXCLUDED_PROJECTS}", ",");\n   end Documentation;\nend Root;\n',
                        encoding="utf-8")
        gpr = root.relative_to(ROOT).as_posix()
        closure, missing = docs.project_closure(gpr)
        if missing:
            raise docs.DocsError(docs.ALIRE_HINT.format(target="docs-check"))
        keep = {(ROOT / p["gpr"]).resolve() for p in chosen} | {root.resolve()}
        docs.run_gnatdoc(release.gnatdoc, gpr, work / "native/api", work / "gnatdoc.log",
                         docs.exclusion_argument([p for p in closure if p not in keep]))
        directories = [d for p in chosen for d in p["source_dirs"]]
        packages = sorted(u.name for u in docs.scan_dirs(directories).values() if not u.private_unit)
        outcome = {"packages": len(packages), "native_pages": len(package_names(work / "native/api"))}
        outcome |= release.enhance(ROOT, work, work / "native", directories, packages, (2,))
        if passed(outcome):
            outcome["operators"] = [e for e in callables(work / "site-2", ROOT) if e["name"].startswith('"')]
        return outcome

    with ThreadPoolExecutor(2) as pool:
        control, full = pool.map(one, ("published", "optimization"), (projects, [*projects, optimization]))
    config = tomllib.loads((ROOT / docs.CONFIG).read_text(encoding="utf-8"))["sources"]["packages"]
    # Until the library is published, the control has exactly the published packages.
    good = passed(control) and control["packages"] == len(
        [p for p in config if not p.startswith("Market.Optimization")])
    control["state"] = "control passed" if good else "CONTROL FAILED"
    control["operator_state"] = operator_state(control.get("operators", []),
                                               control.get("inventoried_operators", []))
    # With the library, nothing of the control may be lost.
    least = {k: control.get("counts", {}).get(k, 0) for k in LEAST} | {"public_packages": full["packages"]}
    full["state"] = private_state(full, out / "corpus-optimization", "Market.Optimization.Selection_Order", least)
    if full["state"] == "resolved":
        before, after = (destinations(out / f"corpus-{label}/site-2") for label in ("published", "optimization"))
        full["state"], full["lost"] = compare(before, after, full["packages"] - control["packages"])
    return {"published": control, "with_optimization": full}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--gnatdoc", default=os.environ.get("GNATDOC", "gnatdoc"))
    parser.add_argument("--toolchain", type=Path, help="copy of toolchain.json that names another release")
    parser.add_argument("--corpus", action="store_true", help="also run the published libraries")
    args = parser.parse_args()
    if args.toolchain:
        docs.TOOLCHAIN = args.toolchain.resolve()
    release = Release(args.gnatdoc)
    out = docs.OUT / "upstream" / release.version
    # An interrupted run must not leave the previous result.
    docs.write_json(out / "report.json", {"enhancer": release.version, "incomplete": True})
    report = {"enhancer": release.version, "u13": u13(release, out / "u13"), "u14": u14(release, out)}
    if args.corpus:
        report["corpus"] = corpus(release, out)
    docs.write_json(out / "report.json", report)
    print(f"enhancer {release.version}")
    failed = False
    rows = [(f"U13 {k}", v, v["state"]) for k, v in report["u13"].items()]
    rows += [("U14 operators", report["u14"], report["u14"]["state"]),
             ("U14 named functions", report["u14"], report["u14"]["control"])]
    if args.corpus:
        published = report["corpus"]["published"]
        rows += [("corpus published", published, published["state"]),
                 ("corpus U14 operators", published, published["operator_state"]),
                 ("corpus U13 market_optimization", report["corpus"]["with_optimization"],
                  report["corpus"]["with_optimization"]["state"])]
    for name, outcome, state in rows:
        failed |= state == "CONTROL FAILED"
        errors = [f"{s}: {outcome[s][1]}" for s in outcome["steps"]
                  if outcome.get(s, [0])[0] != 0]
        print(f"  {name}: {state}" + (f" ({errors[0]})" if errors else ""))
    print(f"report: {(out / 'report.json').relative_to(ROOT)}")
    return 1 if failed else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except docs.DocsError as error:
        sys.exit(f"qualify: {error}")
