{ pkgs }:
{
  nanobind = pkgs.python312.pkgs.nanobind;
  cffiPython = pkgs.python312.withPackages (ps: [ ps.cffi ]);
  protobufPython = pkgs.python312.withPackages (ps: [ ps.grpcio-tools ]);

  # Runtime dependencies outside the angr source graph, from the pinned
  # angr, CLE, and PyVEX derivations. The source-owned packages come from Bazel.
  runtimePython = pkgs.python312.withPackages (ps: with ps; [
    arpy
    bitstring
    cachetools
    capstone
    cart
    cffi
    cxxheaderparser
    gitpython
    lmdb
    minidump
    msgspec
    mulpyplexer
    networkx
    pefile
    platformdirs
    protobuf
    psutil
    pycparser
    pydemumble
    pyelftools
    pyxbe
    rich
    sortedcontainers
    sympy
    typing-extensions
    uefi-firmware
    z3-solver
  ]);
}
