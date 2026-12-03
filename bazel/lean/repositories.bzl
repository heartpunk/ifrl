"""Local Nix tools and pinned third-party Lake artifacts for Lean actions."""

load("@bazel_tools//tools/build_defs/repo:local.bzl", "local_repository")
load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")

_LEAN_COMMIT = "611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9"

_CACHE_MODULES = [
    "Aesop.BuiltinRules",
    "Mathlib.Algebra.Group.Nat.Defs",
    "Mathlib.Algebra.Order.Field.Basic",
    "Mathlib.Algebra.Order.Field.Rat",
    "Mathlib.Algebra.Order.Group.Nat",
    "Mathlib.Algebra.Order.Sub.Basic",
    "Mathlib.Analysis.SpecialFunctions.Pow.Real",
    "Mathlib.Basic.Real.Basic",
    "Mathlib.Data.Int.NatAbs",
    "Mathlib.Data.Nat.Bitwise",
    "Mathlib.Data.Nat.Digits.Lemmas",
    "Mathlib.Data.Nat.Log",
    "Mathlib.Data.Nat.ModEq",
    "Mathlib.Data.Nat.Size",
    "Mathlib.Data.Ordering.Basic",
    "Mathlib.Data.Rat.Cast.Order",
    "Mathlib.Data.Rat.Floor",
    "Mathlib.Data.Rat.Lemmas",
    "Mathlib.Init",
    "Mathlib.Tactic.Bound",
    "Mathlib.Tactic.Linarith.Frontend",
    "Mathlib.Tactic.NormNum.Abs",
    "Mathlib.Tactic.NormNum.DivMod",
    "Mathlib.Tactic.NormNum.Inv",
    "Mathlib.Tactic.NormNum.OfScientific",
    "Mathlib.Tactic.NormNum.Pow",
    "Mathlib.Tactic.Positivity.Finset",
    "Mathlib.Tactic.Ring.RingNF"
]

_BUILD_TARGETS = [
    "+Aesop.BuiltinRules:leanArts",
    "+FloatLib.Floats.Formats.BinaryInterchange.Arithmetic.Runtime:leanArts",
    "+FloatLib.Floats.Formats.BinaryInterchange.Conversion.Cast.Runtime:leanArts",
    "+FloatLib.Floats.Formats.BinaryInterchange.Model.Carrier:leanArts",
    "+FloatLib.Floats.Formats.BinaryInterchange.Operations.Runtime:leanArts",
    "+FloatLib.Numerics.Exact.Dyadic.Order:leanArts"
]

def _nix_tool(ctx, name):
    ctx.getenv("PATH")
    tool = ctx.which(name)
    if tool == None or not str(tool.realpath).startswith("/nix/store/"):
        fail("Run Bazel from a Nix development shell with " + name + " on PATH")
    return str(tool.realpath)

def _run(ctx, argv, **kwargs):
    result = ctx.execute(argv, **kwargs)
    if result.return_code != 0:
        fail("Command failed: {}\n{}\n{}".format(argv, result.stdout, result.stderr))
    return result.stdout.strip()

def _check_lean(ctx, lean):
    if _run(ctx, [lean, "--githash"]) != _LEAN_COMMIT:
        fail("Lean in the development shell must be 4.36.0 (" + _LEAN_COMMIT + ")")

def _tools(ctx):
    lean = _nix_tool(ctx, "lean")
    _check_lean(ctx, lean)
    ctx.file("BUILD.bazel", "")
    ctx.file("tools.bzl", "LEAN = {}\n".format(repr(lean)))

_tools_repository = repository_rule(implementation = _tools, configure = True, local = True)

def _artifacts(ctx):
    manifest = ctx.read(ctx.attr._manifest)
    packages = {item["name"]: item["rev"] for item in json.decode(manifest)["packages"]}
    cached = ctx.getenv("IFRL_LEAN_ARTIFACTS")
    if cached:
        source = ctx.path(cached)
        if not str(source.realpath).startswith("/nix/store/"):
            fail("IFRL_LEAN_ARTIFACTS must point to an immutable Nix store snapshot")
        receipt = json.decode(ctx.read(source.get_child("receipt.json")))
        pins = receipt["pins"]["dependencies"]
        if receipt["leanCommit"] != _LEAN_COMMIT or any([pins.get(name) != rev for name, rev in packages.items()]):
            fail("IFRL_LEAN_ARTIFACTS does not match the pinned Lean or Lake dependencies")
        for package in sorted(receipt["packages"]):
            if package not in packages:
                fail("Unexpected package in IFRL_LEAN_ARTIFACTS: " + package)
            ctx.symlink(source.get_child("packages").get_child(package).get_child("build").get_child("lib").get_child("lean"), "lib/" + package)
    else:
        lean = _nix_tool(ctx, "lean")
        lake = _nix_tool(ctx, "lake")
        _check_lean(ctx, lean)
        ctx.file("lakefile.toml", ctx.read(ctx.attr._lakefile))
        ctx.file("lean-toolchain", "leanprover/lean4:v4.36.0\n")
        ctx.file("lake-manifest.json", manifest)
        env = {
            "GIT_TERMINAL_PROMPT": "0",
            "LAKE_ARTIFACT_CACHE": "false",
            "LAKE_CACHE_DIR": "",
            "LEAN_PATH": "",
            "LEAN_SRC_PATH": "",
            "MATHLIB_CACHE_DIR": str(ctx.path(".mathlib-cache")),
            "MATHLIB_NO_CACHE_ON_UPDATE": "1",
        }
        _run(ctx, [lake, "exe", "cache", "get"] + _CACHE_MODULES, environment = env, timeout = 1800)
        if ctx.getenv("IFRL_LEAN_ARTIFACTS_CACHE_ONLY") != "1":
            _run(ctx, [lake, "build"] + _BUILD_TARGETS, environment = env, timeout = 1800)
        for package in sorted(packages):
            directory = ctx.path(".lake/packages/" + package + "/.lake/build/lib/lean")
            if directory.exists:
                ctx.symlink(directory, "lib/" + package)

    ctx.file("BUILD.bazel", """\
package(default_visibility = ["//visibility:public"])
_artifacts = glob(["lib/**/*.olean", "lib/**/*.olean.*", "lib/**/*.ir", "lib/**/*.ir.sig"], allow_empty = False)
exports_files(_artifacts)
filegroup(name = "artifacts", srcs = _artifacts)
""")

_artifact_repository = repository_rule(
    implementation = _artifacts,
    attrs = {
        "_lakefile": attr.label(default = "//bazel/lean:lakefile.toml"),
        "_manifest": attr.label(default = "//bazel/lean:lake-manifest.json"),
    },
)

def _lean_repositories(ctx):
    packages = json.decode(ctx.read(Label("//bazel/lean:lake-manifest.json")))["packages"]
    revisions = {pkg["name"]: pkg["rev"] for pkg in packages}
    aesop = revisions["aesop"]
    source_build = Label("//bazel/lean/aesop:source.BUILD.bazel")
    http_archive(
        name = "ifrl_aesop_source",
        url = "https://codeload.github.com/leanprover-community/aesop/tar.gz/" + aesop,
        sha256 = "124d88dd049f354e09ccee1e99cf7488f42e986f1c00a40ca39e46647d26c3dd",
        strip_prefix = "aesop-" + aesop,
        type = "tar.gz",
        build_file = source_build,
    )
    batteries = revisions["batteries"]
    http_archive(
        name = "ifrl_batteries_source",
        url = "https://codeload.github.com/leanprover-community/batteries/tar.gz/" + batteries,
        sha256 = "dfb91e30d8a0f7665d3b7c1ca7ffcae70e973d35a6a6cea09a913589a64fd016",
        strip_prefix = "batteries-" + batteries,
        type = "tar.gz",
        build_file = Label("//bazel/lean/batteries:source.BUILD.bazel"),
    )
    aesop_module = ctx.path(source_build).dirname.get_child("module")
    local_repository(name = "ifrl_aesop", path = str(aesop_module))
    floatlib = revisions["floatlib"]
    http_archive(
        name = "ifrl_floatlib_source",
        url = "https://codeload.github.com/lean-dojo/FloatLib/tar.gz/" + floatlib,
        sha256 = "81e701fa0a1ded0250fa693ce0098248353fd4a2bb5ab3e8b3a462e265c6c839",
        strip_prefix = "FloatLib-" + floatlib,
        type = "tar.gz",
        build_file = Label("//bazel/lean/floatlib:source.BUILD.bazel"),
    )
    mathlib = revisions["mathlib"]
    http_archive(
        name = "ifrl_mathlib_source",
        url = "https://codeload.github.com/leanprover-community/mathlib4/tar.gz/" + mathlib,
        sha256 = "0fe05bcc667f0b0dbcd7e7e10f4614a474eb6715bac250182d0281bb7c9c876f",
        strip_prefix = "mathlib4-" + mathlib,
        type = "tar.gz",
        build_file = Label("//bazel/lean/mathlib:source.BUILD.bazel"),
    )
    _tools_repository(name = "ifrl_lean_tools")
    _artifact_repository(name = "ifrl_lean_artifacts")
    return ctx.extension_metadata(reproducible = True)

lean_repositories = module_extension(implementation = _lean_repositories)

def _floatlib_module(ctx):
    parent = ctx.path(Label("//bazel/lean/floatlib:source.BUILD.bazel")).dirname
    local_repository(name = "ifrl_floatlib", path = str(parent.get_child("module")))
    return ctx.extension_metadata(reproducible = True)

floatlib_module = module_extension(implementation = _floatlib_module)

def _batteries_module(ctx):
    parent = ctx.path(Label("//bazel/lean/batteries:source.BUILD.bazel")).dirname
    local_repository(name = "ifrl_batteries", path = str(parent.get_child("module")))
    return ctx.extension_metadata(reproducible = True)

batteries_module = module_extension(implementation = _batteries_module)

def _mathlib_module(ctx):
    parent = ctx.path(Label("//bazel/lean/mathlib:source.BUILD.bazel")).dirname
    local_repository(name = "ifrl_mathlib", path = str(parent.get_child("module")))
    return ctx.extension_metadata(reproducible = True)

mathlib_module = module_extension(implementation = _mathlib_module)
