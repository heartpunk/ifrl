"""Sources selected by the pinned nixpkgs angr and PyVEX derivations."""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")

_PYVEX = "c504edc3ac134b2bb2f0003e6243ebaad61fb094"
# The gitlink at PyVEX v10.0.7, which nixpkgs fetches with submodules.
_VEX = "fd41c675d50845b0aadd0b42ac7490038e2f3d82"

def _nix_tools(ctx):
    tools = {
        "CFFI_PYTHON": "IFRL_ANGR_BAZEL_CFFI_PYTHON",
        "CPP": "IFRL_ANGR_BAZEL_CPP",
        "PROTOBUF_PYTHON": "IFRL_ANGR_BAZEL_PROTOBUF_PYTHON",
    }
    paths = []
    for name, variable in tools.items():
        path = ctx.getenv(variable)
        if not path or not path.startswith("/nix/store/"):
            fail("Run Bazel in the IFRL angr Nix development shell to supply " + variable)
        paths.append("{} = {}".format(name, repr(path)))
    # The worker image includes these exact Nix tools. Python uses its store
    # prefix to find site-packages, which is lost when REAPI stages only the executable.
    ctx.file("paths.bzl", "\n".join(paths) + "\n")
    for name, variable in {
        "nanobind": "IFRL_ANGR_BAZEL_NANOBIND",
        "python_include": "IFRL_ANGR_BAZEL_PYTHON_INCLUDE",
    }.items():
        path = ctx.getenv(variable)
        if not path or not path.startswith("/nix/store/") or not ctx.path(path).exists:
            fail("Run Bazel in the IFRL angr Nix development shell to supply " + variable)
        ctx.symlink(path, name)
    ctx.file("BUILD.bazel", ctx.read(Label("//bazel/angr:nix-tools.BUILD.bazel")))

_nix_tools_repository = repository_rule(
    implementation = _nix_tools,
    configure = True,
    local = True,
)

def _release(name, version, sha256):
    http_archive(
        name = "ifrl_" + name.replace("-", "_") + "_source",
        build_file = Label("//bazel/angr/" + name + ":source.BUILD.bazel"),
        sha256 = sha256,
        strip_prefix = name + "-" + version,
        type = "tar.gz",
        url = "https://codeload.github.com/angr/" + name + "/tar.gz/refs/tags/v" + version,
    )

def _angr_repositories(ctx):
    _nix_tools_repository(name = "ifrl_angr_tools")
    http_archive(
        name = "ifrl_angr_source",
        build_file = Label("//bazel/angr/angr:source.BUILD.bazel"),
        files = {
            "native/" + crate + "/BUILD.bazel": Label("//bazel/angr/angr/native:" + crate + ".BUILD.bazel")
            for crate in ["angr", "clarirs-core", "clarirs-num", "clarirs-vsa", "clarirs-z3"]
        },
        patch_strip = 1,
        patches = [Label("//bazel/angr/angr:cxxheaderparser-compat.patch")],
        sha256 = "075e181bcaf5aebdc9598f9cd213c8ee4f1bc35e98abd25598c6f65be00d8a39",
        strip_prefix = "angr-10.0.7",
        type = "tar.gz",
        url = "https://codeload.github.com/angr/angr/tar.gz/refs/tags/v10.0.7",
    )
    _release("archinfo", "10.0.7", "49257c995858f9d02a07356e3b361f70d3b145c218d377d0137fd94bf1f4c759")
    _release("cle", "10.0.7", "be7c4cddb890665846ae6f1fa708116d94b1c14ec4c4cdff03e0007672477c65")
    _release("angr-data", "0.2.0", "2d90b8b1eb37f2afa7d2258c3f01c2dcc646435cf4bbc7656a0757eb09b6da2c")
    _release("pypcode", "4.1.0", "59d7a51987781b13097a8e83295e6b822912c6c1dfdb0e7ede038e312e20b472")
    http_archive(
        name = "ifrl_pyvex_source",
        build_file = Label("//bazel/angr/pyvex:source.BUILD.bazel"),
        sha256 = "a413738e723b3fb0dd3770abbd03e03362786242f665210df6f08dbd5ec4c720",
        strip_prefix = "pyvex-" + _PYVEX,
        type = "tar.gz",
        url = "https://codeload.github.com/angr/pyvex/tar.gz/" + _PYVEX,
    )
    http_archive(
        name = "ifrl_vex_source",
        build_file = Label("//bazel/angr/vex:source.BUILD.bazel"),
        patches = [
            Label("//nix/angr/patches:vex-pclmul-ignore-register-rex-x.patch"),
            Label("//nix/angr/patches:vex-cmpxchg-preserve-rax.patch"),
            Label("//nix/angr/patches:vex-rotate-through-carry-preserve-zero-count-flags.patch"),
            Label("//nix/angr/patches:vex-fchs-clear-c1.patch"),
        ],
        # IFRL's existing patches are relative to the PyVEX worktree.
        patch_strip = 2,
        sha256 = "8231344431911347ccb1cc8262baeb219fb35485c6761ab93c2f80b33e409e57",
        strip_prefix = "vex-" + _VEX,
        type = "tar.gz",
        url = "https://codeload.github.com/angr/vex/tar.gz/" + _VEX,
    )
    return ctx.extension_metadata(reproducible = True)

angr_repositories = module_extension(implementation = _angr_repositories)
