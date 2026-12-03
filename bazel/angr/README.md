# angr Bazel build

Use the IFRL Nix shell and select the pinned angr toolchain.

```sh
nix develop .#angr --no-write-lock-file --command \
  bazel build --config=angr //bazel/angr:angr
```

The aggregate builds the native products and the Python library graph on x86-64
Linux. Use `//bazel/angr:python` as the Python dependency. The Nix package
`angr-bazel-runtime-python` provides the interpreter and the external runtime
dependencies.

The graph follows the stock angr 10.0.7 derivation at nixpkgs
`64ddccbf374aab3ea6affce4244416f3bc0028da`. The angr phases and Rust
invocations came from RewindVM run `22384fc1b29a3b11`. The VEX/PyVEX
translation units and CFFI inputs follow the pinned PyVEX CMake build. PyPCODE
uses its pinned SLEIGH compiler and compiles each language specification as a
separate action.

The four existing IFRL patches apply to the VEX source archive in the order
used by the Nix overlay. A patch edit that changes only a VEX translation unit
can reuse the other compile actions and the header and CFFI generators.
