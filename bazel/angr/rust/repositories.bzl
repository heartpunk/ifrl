"""Expose the compiler and Z3 selected by the pinned IFRL Nix shell."""

def _nix_path(ctx, name, require_exists = True):
    value = ctx.getenv(name)
    if not value or not value.startswith("/nix/store/") or (require_exists and not ctx.path(value).exists):
        fail("Run Bazel from the IFRL Nix development shell to supply " + name)
    return ctx.path(value)

def _rust_repository_impl(ctx):
    rustc = _nix_path(ctx, "IFRL_ANGR_RUSTC")
    cargo = _nix_path(ctx, "IFRL_ANGR_CARGO")
    # Cargo metadata only needs cargo and rustc. Bazel checks the Z3 input
    # when the compiled solver target is requested.
    z3_lib = _nix_path(ctx, "IFRL_ANGR_Z3_LIB", require_exists = False).get_child("libz3.so")
    result = ctx.execute([str(rustc), "--print", "sysroot"])
    if result.return_code:
        fail("Could not locate the Nix Rust sysroot: " + result.stderr)
    sysroot = ctx.path(result.stdout.strip())
    ctx.symlink(rustc, "bin/rustc")
    ctx.symlink(rustc.dirname.get_child("rustdoc"), "bin/rustdoc")
    ctx.symlink(cargo, "bin/cargo")
    ctx.symlink(sysroot.get_child("lib"), "lib")
    ctx.symlink(z3_lib, "z3/libz3.so")
    ctx.file("BUILD.bazel", ctx.read(ctx.attr._build_file))

_rust_repository = repository_rule(
    implementation = _rust_repository_impl,
    attrs = {
        "_build_file": attr.label(default = Label("//bazel/angr/rust:toolchain.BUILD.bazel")),
    },
    configure = True,
    local = True,
)

def _angr_rust_repositories_impl(ctx):
    _rust_repository(name = "ifrl_angr_rust")
    return ctx.extension_metadata(reproducible = True)

angr_rust_repositories = module_extension(implementation = _angr_rust_repositories_impl)
