"""Place the frozen RewindVM UTEM compiler graph next to its source files."""

import argparse
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path

OWNERS = {"ayxg": "ayxg", "wruh": "wruh", "utemReborn": "utem"}
COMPILER_ARGS = ["-o", "-i", "-c", "--setup", "--json"]


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def verify_model(model, expected_digest):
    seal = model / "frozen.sha256"
    if digest(seal) != expected_digest:
        raise ValueError("Frozen model differs from its verified receipt")
    for line in seal.read_text().splitlines():
        expected, name = line.split("  ", 1)
        file = model / name
        if file.resolve() != file or digest(file) != expected:
            raise ValueError(f"Frozen model input changed: {name}")


def load(path):
    return json.loads(path.read_text())


def starlark(value):
    if isinstance(value, bool):
        return str(value)
    if isinstance(value, dict):
        entries = (f"{starlark(key)}: {starlark(item)}" for key, item in sorted(value.items()))
        return "{" + ", ".join(entries) + "}"
    return json.dumps(value)


def target(rule, **attrs):
    lines = [rule + "("]
    for name, value in attrs.items():
        if isinstance(value, list):
            lines.extend([f"    {name} = [", *(f"        {starlark(v)}," for v in value), "    ],"])
        else:
            lines.append(f"    {name} = {starlark(value)},")
    return "\n".join([*lines, ")"])


def label(owner, source, current_owner, current_package, name=None):
    prefix = "@" + owner if owner != current_owner else ""
    name = name or source.stem
    package = "" if source.parent == Path(".") else source.parent.as_posix()
    if not prefix and source.parent == current_package:
        return ":" + name
    return f"{prefix}//{package}:{name}"


def source_for(action, owner, checkout):
    source = Path(action["sourceGuest"]).relative_to("/build/workspace")
    if owner != "utem":
        source = source.relative_to(Path(".lake/packages") / owner)
    if digest(checkout / owner / source) != action["baselineSourceSha256"]:
        raise ValueError(f"Recorded source differs from {owner}/{source}")
    return source


def compile_flags(action):
    args = action["argv"][2:]
    seen = []
    flags = []
    while args:
        arg, *args = args
        if arg.startswith("-D"):
            flags.append(arg)
        elif arg in COMPILER_ARGS:
            seen.append(arg)
            if arg != "--json":
                _, *args = args
        else:
            raise ValueError(f"Unsupported compiler argument {arg} for {action['module']}")
    if seen != COMPILER_ARGS:
        raise ValueError(f"Unexpected output flags for {action['module']}: {seen}")
    return flags


def write_packages(model, checkout):
    manifest = load(model / "model.json")
    actions = [load(path) for path in sorted((model / "actions").glob("m.*.json"))]
    if manifest["scope"] != "endpoint" or len(actions) != len(manifest["actions"]):
        raise ValueError("Expected a frozen compiler and proof audit model")
    audit = load(model / "actions/proof_audit.json")
    if audit["argv"][1:] != ["-DwarningAsError=true", "tests/ProofAudit.lean"]:
        raise ValueError("Unexpected proof audit invocation")

    locations = {}
    products = {action["module"]: set(action["outputs"]) for action in actions}
    for action in actions:
        owner = OWNERS[action["package"]]
        source = source_for(action, owner, checkout)
        if action["module"] != ".".join(source.with_suffix("").parts) or action["module"] in locations:
            raise ValueError(f"Ambiguous module {action['module']} for {owner}/{source}")
        locations[action["module"]] = (owner, source)

    blocks = defaultdict(list)
    for action in actions:
        name = action["module"]
        owner, source = locations[name]
        setup = action["setup"]
        if not setup["isModule"] or setup["plugins"] or setup["dynlibs"]:
            raise ValueError(f"{name} needs unsupported module setup")
        dependencies = []
        external = False
        for dep, groups in setup["importArts"].items():
            files = [action["mounts"][path] for group in groups for path in group]
            shapes = [part.rsplit("/", 1)[1].split(".", 1)[1] for part in files]
            if list(map(len, groups)) != [2, 2] or shapes != ["olean", "olean.server", "ir.sig", "ir"]:
                raise ValueError(f"Unexpected Lean import partitions in {name} -> {dep}")
            if all(part.startswith("external_files/") for part in files):
                external = True
            elif all(part.startswith("artifacts/") and part in products[dep] for part in files):
                dependencies.append(label(*locations[dep], owner, source.parent))
            else:
                raise ValueError(f"Unexpected import storage in {name} -> {dep}")
        flags = compile_flags(action)
        attrs = {"flags": flags} if flags else {}
        if external:
            attrs["external"] = True
        if dependencies:
            attrs["deps"] = sorted(dependencies)
        blocks[owner, source.parent].append(target(
            "lean_module",
            name=source.stem,
            src=source.name,
            module_name=name,
            package_name=setup["package"],
            options=setup["options"],
            visibility=["//visibility:public"],
            **attrs,
        ))

    source = source_for(audit, "utem", checkout)
    required = {part for part in audit["mounts"].values() if part.startswith("artifacts/") and part.endswith(".olean")}
    if required != {part for parts in products.values() for part in parts if part.endswith(".olean")}:
        raise ValueError("The audit's first-party closure differs from the compiler graph")
    blocks["utem", source.parent].append(target(
        "lean_audit",
        name="proof_audit",
        src=source.name,
        deps=sorted(label(owner, path, "utem", source.parent) for owner, path in locations.values()),
        external=True,
        flags=audit["argv"][1:-1],
        visibility=["//visibility:public"],
    ))

    blocks["utem", Path(".")].append(
        target("alias", name="check", actual="//tests:proof_audit")
    )

    # AYXG's public source archive must cross the new Bazel package boundaries.
    ayxg_packages = sorted(package for owner, package in blocks if owner == "ayxg")
    for package in ayxg_packages:
        blocks["ayxg", package].append(
            'filegroup(name = "sources", srcs = glob(["**/*.lean"]), visibility = ["//:__pkg__"])'
        )

    for (owner, package), targets in sorted(blocks.items()):
        load_rules = '"lean_audit"' if (owner, package) == ("utem", source.parent) else '"lean_module"'
        output = checkout / owner / package / "BUILD.bazel"
        output.write_text("\n\n".join([
            f"# Generated by IFRL bazel/lean/from_rewind.py from RewindVM run {manifest['run']}.",
            f'load("@ifrl//bazel/lean:defs.bzl", {load_rules})',
            *targets,
        ]) + "\n")
    return ayxg_packages


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("checkout", type=Path, help="Parent of the AYXG, WRUH and UTEM checkouts")
    parser.add_argument("--frozen-sha256", required=True)
    args = parser.parse_args()

    model = args.model.resolve()
    verify_model(model, args.frozen_sha256)
    for package in write_packages(model, args.checkout):
        print(f"//{package}:sources")


if __name__ == "__main__":
    main()
