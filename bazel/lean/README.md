# Lean build rules

Run `nix develop -c bazel build //bazel/lean/smoke:smoke` to compile a module and check it with Lean. The rules discover Lean 4.36.0 and Python in the Nix development shell and run on the local Bazel executor. In a consumer checkout, build the target directly from the source package. UTEM exposes the recorded proof audit as `//:check`.

On first use, Bazel prepares the pinned third-party Lake artifacts. For an existing immutable snapshot from the same toolchain and package pins, set `IFRL_LEAN_ARTIFACTS` to its Nix store path. Bazel declares the third-party artifacts as inputs to the actions that need them.

Regenerate the source-adjacent BUILD files with `python3 bazel/lean/from_rewind.py MODEL CHECKOUTS --frozen-sha256 DIGEST`. Use the endpoint model and digest from the Rewind freeze receipt, and a directory containing the matching `ayxg`, `wruh`, and `utem` checkouts. The generator checks the frozen controls and source bytes before emitting the rules. Capture a fresh graph when Lake imports, options, or generated inputs change.
