"""Create a fresh Bazel workspace from source files only, never caller BUILD code."""

import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

RULES = Path(__file__).resolve().parents[2] / "bazel/lean"
# These are checksums of reviewed Lake configuration files.
# Fail closed if a package changes its targets, source layout or options.
PROFILES = {
    "ifrl": (
        "03964c06a911260d2a38dfb96509c35ab7c7271ac3891b9feab52cd3082c3691",
        "LeanChecks",
    ),
    "ayxg": (
        "b7345069f3b25c1102384b91d2168fb35a8493882641a9d65f91edd3f014fa83",
        "Ayxg",
    ),
    "wruh": (
        "b24a4cc554a8efd1c9fb436627c7274c07ceab780dc11bddbb39a544f363521c",
        "Wruh",
    ),
    "utem": (
        "a058b9410aec5283bad540dd99ddc888d6903a6ca5b6663744cb1d25178a743a",
        "UtemReborn FutamuraCore FirstFutamura Reference",
    ),
    "equanimity": (
        "3054e3ca68e731ed69ae65eb464bb25c351db84df4f4d24fbeb1506a53f39642",
        "Equanimity Domains Ports StageExecution FetchDecodeStep LayerOneSketch",
    ),
    "ixyk": (
        "7e7afa532073c1a61cf7075963e68c9a032a235c12ddffc7fff1fb0abda4e0e7",
        "Ixyk",
    ),
}
# IFRL reaches main before its callers. The files currently on the two
# default branches have identical targets, layout and options. Only their
# dependency declarations change when each caller switches to main.
PRE_MIGRATION_DIGESTS = {
    "wruh": "9bf02323492d3d07df06b6fcfdd4427b82a6c0148676b2e9992ada1ca3ea2549",
    "utem": "5a6aa7e67f59ea2c72ce6e3b6027a629f798c1959635d31a89dff66b18730477",
}
IXYK = {
    "lean_lib Ixyk": "Ixyk",
    "lean_exe «ixyk-golden-check» where": "Ixyk.GoldenCheck",
    "lean_exe «ixyk-differential-eval» where": "Ixyk.DifferentialEval",
}
IMPORT = re.compile(
    r"^\s*(?:(?:public|private|meta)\s+)*import\s+(all\s+)?([\w.]+)", re.MULTILINE
)
MODULE = re.compile(r"^module\s*(?:--.*)?$", re.MULTILINE)


def regular(base, path):
    if (
        path.resolve() != path.absolute()
        or not path.is_relative_to(base)
        or not path.is_file()
    ):
        raise ValueError(f"expected regular input {path}")
    return path.read_text()


def graph(project, repo, declaration, workspace):
    digest, targets = PROFILES[repo]
    config = regular(
        project, project / ("lakefile.toml" if repo == "ifrl" else "lakefile.lean")
    )
    if repo == "ixyk":
        targets = IXYK[declaration]
        marker = "@[default_target]\n" + declaration
        if config.count(marker) != 1:
            raise ValueError("wrong default")
        config = config.replace(marker, declaration)
    if hashlib.sha256(config.encode()).hexdigest() not in (
        digest, PRE_MIGRATION_DIGESTS.get(repo)
    ):
        raise ValueError("review the changed default module profile")
    base = project / "design" if repo == "equanimity" else project
    packages = project / ".lake/packages"
    modules = {}
    roots = []
    libraries = [
        (
            base,
            {"utem": "utemReborn", "ifrl": "ifrlLeanArtifacts"}.get(repo, repo),
            targets,
        )
    ]
    if repo in ("ayxg", "wruh", "utem", "equanimity"):
        manifest = json.loads(regular(project, project / "lake-manifest.json"))
        pins = {p["name"]: p["rev"] for p in manifest["packages"]}
        for p in json.loads((RULES / "lake-manifest.json").read_text())["packages"]:
            if pins.get(p["name"]) != p["rev"]:
                raise ValueError("dependency drift: " + p["name"])
        for pkg, names in [
            ("floatlib", "FloatLib"),
            ("ayxg", "Ayxg"),
            ("wruh", "Wruh"),
            ("utemReborn", "UtemReborn FutamuraCore FirstFutamura Reference"),
        ]:
            if pkg in pins:
                libraries.append((packages / pkg, pkg, names))
    for directory, package, names in libraries:
        for name in names.split():
            stem = directory / name.replace(".", "/")
            files = [stem.with_suffix(".lean"), *sorted(stem.rglob("*.lean"))]
            for path in files:
                module = ".".join(path.relative_to(directory).with_suffix("").parts)
                if module in modules or not re.fullmatch(r"[\w.]+", module):
                    raise ValueError(module)
                modules[module] = (path, package)
                if directory == base and (repo in ("ayxg", "wruh") or module == name):
                    roots.append(module)
    if repo == "ixyk" and targets != "Ixyk":
        for path in (base / "Ixyk").rglob("*.lean"):
            modules[".".join(path.relative_to(base).with_suffix("").parts)] = (
                path,
                "ixyk",
            )
    rules = [
        'load("//bazel/lean:defs.bzl", "lean_module")',
        'load("//bazel/lean:lean_checks.bzl", "lean_export")',
        'load("//bazel/lean:replay.bzl", "lean_paranoid")',
    ]
    seen = set()

    def visit(name):
        if name in seen:
            return
        seen.add(name)
        path, package = modules[name]
        source = regular(project, path)
        local = {
            dep: bool(all_) for all_, dep in IMPORT.findall(source) if dep in modules
        }
        for dep in sorted(local):
            visit(dep)
        stem = name.replace(".", "/")
        dest = workspace / (stem + ".lean")
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(source)
        options = {}
        if package == "floatlib":
            options = {
                "autoImplicit": False,
                "relaxedAutoImplicit": False,
                "pp.unicode.fun": True,
            }
        elif package in ("ayxg", "utemReborn", "equanimity", "wruh"):
            options = {"weak.linter.concreteInstances": False}
        deps = [":" + d for d in sorted(local)]
        private = sorted(d for d in local if local[d])
        rules.append(
            f'lean_module(name={name!r}, module_name={name!r}, src="{stem}.lean", '
            f"package_name={package!r}, options={options!r}, legacy={not MODULE.search(source)!r}, "
            f"transitive_imports=True, deps={deps!r}, private_imports={private!r})"
        )

    for name in roots:
        visit(name)
    # LeanLib.recCollectLocalModules also visits local imports of each
    # default. A Glob.one does not include unrelated sibling executables.
    roots = sorted(name for name in seen if modules[name][1] == libraries[0][1])
    sources = [name.replace(".", "/") + ".lean" for name in roots]
    deps = [":" + name for name in roots]
    rules.append(f'lean_export(name="portable", roots={sources!r}, deps={deps!r})')
    rules.append('lean_paranoid(name="replay", export=":portable")')
    (workspace / "BUILD.bazel").write_text("\n".join(rules) + "\n")
    print(f"{len(seen)} Bazel modules, roots: {roots}")


def prepare(project, repo, declaration, workspace, prefix):
    (workspace / "bazel/lean").mkdir(parents=True)
    for name in [
        "defs.bzl",
        "native.bzl",
        "lean_checks.bzl",
        "replay.bzl",
        "ParanoidAudit.lean",
        "lean_check.sh",
    ]:
        shutil.copyfile(RULES / name, workspace / "bazel/lean" / name)
    (workspace / "bazel/lean/BUILD.bazel").write_text(
        'exports_files(["ParanoidAudit.lean", "lean_check.sh"])'
    )
    graph(project, repo, declaration, workspace)
    with (workspace / "MODULE.bazel").open("w") as module:
        module.write('module(name="ifrl")\n')
        for name in ("ifrl_lean_tools", "ifrl_lean_artifacts"):
            directory = workspace / name
            directory.mkdir()
            (directory / "MODULE.bazel").write_text(f'module(name="{name}")')
            (directory / "BUILD.bazel").write_text(
                'filegroup(name="artifacts", srcs=[], visibility=["//visibility:public"])'
            )
            module.write(f'bazel_dep(name="{name}", version="1.0")\n')
            module.write(f'local_path_override(module_name="{name}", path="{name}")\n')
    tools = workspace / "ifrl_lean_tools"
    # Replay compiles the recorded sources with the sandbox wrapper. It never
    # opts into a caller's prebuilt FloatLib graph or native executable rules.
    (tools / "tools.bzl").write_text(
        f'LEAN = "{tools}/lean"\nFLOATLIB_PREBUILT_MATHLIB = False\n'
    )
    # This workspace and its Bazel output base are unique to a single job. Only
    # third-party Mathlib cache directories are mounted into compiler actions.
    libraries = []
    for pkg in json.loads((RULES / "lake-manifest.json").read_text())["packages"]:
        if pkg["name"] == "floatlib":
            continue
        library = project / ".lake/packages" / pkg["name"] / ".lake/build/lib/lean"
        if library.is_dir() and library.resolve() == library:
            libraries.append(str(library))
    (tools / "settings.json").write_text(json.dumps([prefix, libraries]))
    for tool in (
        "lean",
        "leanexport",
        "leanchecker",
        "leanchecker-paranoid",
        "lean4lean",
        "nanoda_bin",
        "con-ron",
        "con-leche",
    ):
        shutil.copyfile(Path(__file__).with_name("sandbox.py"), tools / tool)
        (tools / tool).chmod(0o755)


if __name__ == "__main__":
    prepare(
        Path(sys.argv[1]).resolve(),
        sys.argv[2],
        sys.argv[3],
        Path(sys.argv[4]),
        sys.argv[5],
    )
