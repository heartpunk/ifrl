"""Sources selected by the pinned nixpkgs angr and PyVEX derivations."""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")

_PYVEX = "c504edc3ac134b2bb2f0003e6243ebaad61fb094"
# The gitlink at PyVEX v10.0.7, which nixpkgs fetches with submodules.
_VEX = "fd41c675d50845b0aadd0b42ac7490038e2f3d82"

def _angr_repositories(ctx):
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
