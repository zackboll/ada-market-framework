#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Test one released ada-gnatdoc-enhancer against findings U13 and U14.

The fixtures beside this file are small Ada projects. ``--corpus`` also runs
this repository's published libraries together with ``market_optimization``,
the authentic case behind U13. The release is the one ``toolchain.json`` pins,
or the one a copy of that file names (``--toolchain``), so another release can
be tested without changing the pin. Nothing outside ``build/docs`` is written.

Findings are reported as ``reproduced``, ``resolved`` or ``changed`` (neither
the recorded failure nor the expected result). The exit status is 0 when every
control passes, whatever the state of the findings, and 1 otherwise: without
passing controls the states mean nothing.

Usage, from the repository root (``--corpus`` needs the Alire environment):
    python3 -B docs/gnatdoc/tests/upstream/qualify.py [--gnatdoc PATH]
        [--toolchain FILE] [--corpus]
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

ROOT = docs.ROOT
MISMATCH = "public package inventory mismatch: ['{}']"
# Case: (public packages, finding or None for a control)
U13 = {"private_generic": (["Repro"], "U13"), "private_generic_split": (["Repro"], "U13"),
       "control_private_package": (["Repro"], None),
       "control_public_generic": (["Repro", "Repro.Hidden"], None),
       "control_private_with": (["Repro", "Repro.Hidden"], None)}
SECTION = re.compile(r"<h4[^>]*>(.*?)</h4>((?:\s*<a class=\"view-source\".*?</a>)*)\s*"
                     r"<pre class=ada-code-snippet><code>(.*?)</code></pre>", re.S)
LINK = re.compile(r'href="([^"#]*)#L(\d+)">View (specification|body)<')


def text(markup: str) -> str:
    return " ".join(html.unescape(re.sub(r"<[^>]+>", "", markup)).split())


def tokens(code: str) -> list[str]:
    return re.findall(r'"[^"]*"|\w+|:=|[^\w\s]', code)


def callables(site: Path, source_root: Path) -> list[dict]:
    """Every documented function and procedure with its source links. A link
    counts only if the line it names starts the same declaration."""
    found = []
    for page in sorted((site / "api").glob("*.html")):
        for name, links, code in SECTION.findall(page.read_text(encoding="utf-8")):
            profile = tokens(text(code).removesuffix(";"))
            if profile[:1] not in (["function"], ["procedure"]):
                continue
            entry = {"name": text(name), "profile": " ".join(profile), "specification": False, "body": False}
            for href, line, kind in LINK.findall(links):
                path = source_root / href.removeprefix("source/").removesuffix(".html")
                rest = "\n".join(path.read_text(encoding="utf-8").splitlines()[int(line) - 1:])
                start = tokens(re.sub(r"--.*", "", rest))[:len(profile)]
                entry[kind] = [t.lower() for t in start] == [t.lower() for t in profile]
            found.append(entry)
    return found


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
                packages: list[str]) -> dict:
        """Pin the native pages (schema 2), enhance a copy and verify it."""
        config, site = work / "enhance.toml", work / "site"
        relative = config.relative_to(root).as_posix()
        config.write_text(configuration(directories, packages), encoding="utf-8")

        def run(name: str, *command) -> tuple[int, str]:
            result = subprocess.run([str(c) for c in command], cwd=root, capture_output=True, text=True,
                                    timeout=600)
            output = result.stdout if result.returncode == 0 else (result.stderr or result.stdout)
            (work / f"{name}.log").write_text(output, encoding="utf-8")
            return result.returncode, output.strip()

        common = ("--source-root", root, "--config", relative, "--site")
        # Without source browsing first: the package inventory is read in both.
        shutil.copytree(native, work / "site-plain")
        code, output = run("plain", self.program, "enhance", *common, work / "site-plain")
        outcome = {"plain": [code, "" if code == 0 else output.splitlines()[-1]]}
        evidence = work / "evidence.json"
        code, output = run("pin", self.program.with_name("python"), "-I", "-B", self.pin, *common, native,
                           "--output", evidence, "--schema-version", "2")
        outcome["pin"] = [code, "" if code == 0 else output.splitlines()[-1]]
        if code != 0:
            return outcome
        config.write_text(configuration(directories, packages, f"""[source_view]
schema_version = 2
mode = "public-specifications-and-bodies"
native_manifest = "{evidence.relative_to(root).as_posix()}"
native_manifest_sha256 = "{docs.sha256(evidence)}"
"""), encoding="utf-8")
        shutil.copytree(native, site)
        for command in ("enhance", "verify"):
            code, output = run(command, self.program, command, *common, site)
            outcome[command] = [code, "" if code == 0 else output.splitlines()[-1]]
        if outcome["enhance"][0] == 0:
            manifest = json.loads((site / "api/presentation.json").read_text(encoding="utf-8"))
            outcome["counts"] = manifest["counts"]
        return outcome


def passed(outcome: dict) -> bool:
    return all(outcome.get(step, [1])[0] == 0 for step in ("plain", "pin", "enhance", "verify"))


def package_names(api: Path) -> list[str]:
    return sorted(text(re.search(r"<h1>(.*?)</h1>", page.read_text(encoding="utf-8"), re.S)[1])
                  for page in api.glob("*.html") if page.name != "index.html")


def mentions(site: Path, name: str, unit_file: str) -> list[str]:
    """Places that show a unit that must stay private: its page, its source
    pages or a search record of its own."""
    shown = [f"page {p}" for p in package_names(site / "api") if p == name]
    shown += [p.relative_to(site).as_posix() for p in site.rglob(unit_file + ".ad?.html")]
    records = json.loads((site / "api/gnatdoc-search-index.json").read_text(encoding="utf-8"))["records"]
    return shown + [f"search {r['name']}" for r in records if r["name"].lower().startswith(name.lower())]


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


def private_state(outcome: dict, site: Path, unit: str, unit_file: str) -> str:
    if outcome["plain"][0] == 2 and outcome["plain"][1].endswith(MISMATCH.format(unit.lower())):
        return "reproduced"
    if not passed(outcome):
        return "changed"
    outcome["shown"] = mentions(site, unit, unit_file)
    return "changed" if outcome["shown"] else "resolved"


def u13(release: Release, out: Path) -> dict:
    def one(case: str) -> dict:
        packages, finding = U13[case]
        outcome, work = fixture(release, out, [HERE / "u13/base", HERE / "u13" / case], packages)
        if finding:
            outcome["state"] = private_state(outcome, work / "site", "Repro.Hidden", "repro-hidden")
        else:
            hidden = mentions(work / "site", "Repro.Hidden", "repro-hidden") if passed(outcome) else []
            good = passed(outcome) and bool(hidden) == ("Repro.Hidden" in packages)
            outcome["state"] = "control passed" if good else "CONTROL FAILED"
        return outcome

    with ThreadPoolExecutor(3) as pool:
        return dict(zip(U13, pool.map(one, U13)))


def operator_state(entries: list[dict]) -> str:
    linked = [entry[kind] for entry in entries for kind in ("specification", "body")]
    return "resolved" if linked and all(linked) else "changed" if any(linked) else "reproduced"


def u14(release: Release, out: Path) -> dict:
    outcome, work = fixture(release, out, [HERE / "u14"], ["Repro"])
    entries = callables(work / "site", work) if passed(outcome) else []
    operators = [e for e in entries if e["name"].startswith('"')]
    named = [e for e in entries if e not in operators]
    good = len(operators) == 5 and len(named) == 2 and all(e["specification"] and e["body"] for e in named)
    outcome |= {"operators": operators, "named": named, "state": operator_state(operators),
                "control": "control passed" if good else "CONTROL FAILED"}
    return outcome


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
        outcome |= release.enhance(ROOT, work, work / "native", directories, packages)
        if passed(outcome):
            outcome["operators"] = [e for e in callables(work / "site", ROOT) if e["name"].startswith('"')]
        return outcome

    with ThreadPoolExecutor(2) as pool:
        control, full = pool.map(one, ("published", "optimization"), (projects, [*projects, optimization]))
    config = tomllib.loads((ROOT / docs.CONFIG).read_text(encoding="utf-8"))["sources"]["packages"]
    # Until the library is published, the control has exactly the published packages.
    good = passed(control) and control["packages"] == len(
        [p for p in config if not p.startswith("Market.Optimization")])
    control["state"] = "control passed" if good else "CONTROL FAILED"
    control["operator_state"] = operator_state(control.get("operators", []))
    full["state"] = private_state(full, out / "corpus-optimization/site", "Market.Optimization.Selection_Order",
                                  "market-optimization-selection_order")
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
        errors = [f"{s}: {outcome[s][1]}" for s in ("plain", "pin", "enhance", "verify")
                  if outcome.get(s, [0])[0] != 0]
        print(f"  {name}: {state}" + (f" ({errors[0]})" if errors else ""))
    print(f"report: {(out / 'report.json').relative_to(ROOT)}")
    return 1 if failed else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except docs.DocsError as error:
        sys.exit(f"qualify: {error}")
