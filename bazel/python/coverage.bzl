"""Collect branch and subprocess coverage with the caller's pinned Nix Python.

The coverage entry point follows heartpunk/ixyk's .ci/coverage.bzl at
1a24d210a16e77403a085a1c37f056f3aca5ee9e.
"""

def _coverage_entrypoint_impl(ctx):
    files = ctx.attr.package[DefaultInfo].files
    entrypoints = [f for f in files.to_list() if f.path.endswith("/coverage/__main__.py")]
    if len(entrypoints) != 1:
        fail("Expected exactly one Nix coverage/__main__.py")
    return [DefaultInfo(
        files = depset(entrypoints),
        runfiles = ctx.runfiles(transitive_files = files),
    )]

coverage_entrypoint = rule(
    implementation = _coverage_entrypoint_impl,
    attrs = {"package": attr.label(mandatory = True)},
)

def _bootstrap(ctx):
    # rules_python writes its own run-specific rc file, ignoring COVERAGE_RCFILE.
    # Extend that file rather than replacing its source mapping and LCOV export.
    source = ctx.read(Label("@rules_python//python/private:stage2_bootstrap_template.py"))
    replacements = {
        "relative_files = True\n": """relative_files = True
branch = True
parallel = True
patch = subprocess
concurrency = multiprocessing
sigterm = True
data_file = {os.path.join(coverage_dir, ".coverage-" + str(unique_id))}
""",
        "            cov.stop()\n": "            cov.stop()\n            cov.combine()\n",
    }
    for old, new in replacements.items():
        if source.count(old) != 1:
            fail("Unsupported rules_python coverage bootstrap. Check its coverage configuration and child collection.")
        source = source.replace(old, new)
    ctx.file("stage2.py", source)

def _coverage_runtime_impl(ctx):
    environment = ctx.getenv("IFRL_NIX_PYTHON_ROOT") or ctx.getenv("IFRL_ANGR_ENVIRONMENT")
    root = ctx.getenv("IFRL_NIX_PYTHON_RUNTIME") or environment
    for path in [environment, root]:
        if not path or not path.startswith("/nix/store/") or not str(ctx.path(path).realpath).startswith("/nix/store/"):
            fail("Run coverage in the pinned Nix shell with IFRL_NIX_PYTHON_ROOT")
    interpreter = root + "/bin/python3.12"
    version = ctx.execute([
        interpreter,
        "-I",
        "-c",
        "import json, sys; print(json.dumps(dict(zip(('major', 'minor', 'micro'), map(str, sys.version_info[:3])))))",
    ])
    if version.return_code:
        fail("Cannot read the pinned Python version: " + version.stderr)
    package = ctx.path(environment + "/lib/python3.12/site-packages/coverage")
    if not package.get_child("__main__.py").exists:
        fail("The pinned Nix Python environment must include coverage.py")
    ctx.symlink(package, "coverage")
    _bootstrap(ctx)
    ctx.file("BUILD.bazel", """
load(%r, "coverage_entrypoint")
load(%r, "py_runtime")
load(%r, "py_runtime_pair")
filegroup(name = "coverage_files", srcs = glob(["coverage/**/*"], allow_empty = False))
coverage_entrypoint(name = "coverage_tool", package = ":coverage_files")
py_runtime(
    name = "runtime",
    interpreter_path = %r,
    interpreter_version_info = %r,
    python_version = "PY3",
    coverage_tool = ":coverage_tool",
    stage2_bootstrap_template = "stage2.py",
)
py_runtime_pair(name = "pair", py3_runtime = ":runtime")
toolchain(
    name = "toolchain",
    toolchain = ":pair",
    toolchain_type = %r,
    target_compatible_with = [%r, %r],
    visibility = ["//visibility:public"],
)
""" % (
        str(Label("//bazel/python:coverage.bzl")),
        str(Label("@rules_python//python:py_runtime.bzl")),
        str(Label("@rules_python//python:py_runtime_pair.bzl")),
        interpreter,
        json.decode(version.stdout),
        str(Label("@rules_python//python:toolchain_type")),
        str(Label("@platforms//os:linux")),
        str(Label("@platforms//cpu:x86_64")),
    ))

coverage_runtime = repository_rule(
    implementation = _coverage_runtime_impl,
    local = True,
    configure = True,
)
