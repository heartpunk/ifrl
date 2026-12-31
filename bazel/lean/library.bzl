"""Register one IFRL Lean target per source with an explicit import graph."""

load(":defs.bzl", "lean_module")

def lean_modules(srcs, imports, package_name, overrides = {}, **kwargs):
    """Check a package's declared graph against its source glob, then expand it.

    Each path is relative to the package root. Imports are Bazel labels, including
    external modules. Per-module settings (such as legacy imports) override the
    shared defaults. Toolchain modules provided by Lean do not need labels.
    """
    files = {}
    for src in srcs:
        if not src.endswith(".lean"):
            fail("Expected a Lean source, got " + src)
        name = src[:-5].replace("/", ".")
        if name in files:
            fail("Duplicate Lean module: " + name)
        files[name] = src
    if not files or sorted(files) != sorted(imports):
        missing = sorted([name for name in files if name not in imports])
        stale = sorted([name for name in imports if name not in files])
        fail("Lean graph disagrees with sources: undeclared {}, missing {}".format(missing, stale))
    for name in overrides:
        if name not in files:
            fail("No Lean source for override: " + name)
    for name, src in files.items():
        settings = dict(kwargs)
        settings.update(overrides.get(name, {}))
        lean_module(
            name = name,
            src = src,
            module_name = name,
            package_name = package_name,
            transitive_imports = True,
            deps = imports[name],
            **settings
        )
