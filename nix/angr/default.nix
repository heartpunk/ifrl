_final: prev: {
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (_pythonFinal: pythonPrev: {
      pyvex = pythonPrev.pyvex.overridePythonAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ./patches/vex-pclmul-ignore-register-rex-x.patch
          # Temporary backport until the pinned PyVEX includes this fix:
          # https://github.com/angr/vex/pull/107
          ./patches/vex-cmpxchg-preserve-rax.patch
          ./patches/vex-rotate-through-carry-preserve-zero-count-flags.patch
          ./patches/vex-fchs-clear-c1.patch
        ];
      });
    })
  ];
}
