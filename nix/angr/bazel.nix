{ pkgs }:
{
  nanobind = pkgs.python312.pkgs.nanobind;
  cffiPython = pkgs.python312.withPackages (ps: [ ps.cffi ]);
  protobufPython = pkgs.python312.withPackages (ps: [ ps.grpcio-tools ]);
}
