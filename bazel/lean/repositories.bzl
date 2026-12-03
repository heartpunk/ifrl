"""Local Nix tools and pinned third-party Lake artifacts for Lean actions."""

_LEAN_COMMIT = "611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9"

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
    python = _nix_tool(ctx, "python3")
    _check_lean(ctx, lean)
    ctx.file("BUILD.bazel", "")
    ctx.file("tools.bzl", "LEAN = {}\nPYTHON = {}\n".format(repr(lean), repr(python)))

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
        for command in json.decode(ctx.read(ctx.attr._prepare)):
            _run(ctx, [lake] + command, environment = env, timeout = 1800)
        for package in sorted(packages):
            directory = ctx.path(".lake/packages/" + package + "/.lake/build/lib/lean")
            if directory.exists:
                ctx.symlink(directory, "lib/" + package)

    ctx.file("roots", "\n".join(sorted([p.basename for p in ctx.path("lib").readdir()])) + "\n")
    ctx.file("BUILD.bazel", """\
package(default_visibility = ["//visibility:public"])
exports_files(["roots"])
filegroup(
    name = "artifacts",
    srcs = glob(["lib/**/*.olean", "lib/**/*.olean.*", "lib/**/*.ir", "lib/**/*.ir.sig"], allow_empty = False),
)
""")

_artifact_repository = repository_rule(
    implementation = _artifacts,
    attrs = {
        "_lakefile": attr.label(default = "//bazel/lean:lakefile.toml"),
        "_manifest": attr.label(default = "//bazel/lean:lake-manifest.json"),
        "_prepare": attr.label(default = "//bazel/lean:prepare.json"),
    },
)

def _lean_repositories(_ctx):
    _tools_repository(name = "ifrl_lean_tools")
    _artifact_repository(name = "ifrl_lean_artifacts")

lean_repositories = module_extension(implementation = _lean_repositories)
