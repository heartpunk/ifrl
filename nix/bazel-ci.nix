# Add this package to the caller's dev shell alongside its own pinned Bazel.
{ pkgs }:
pkgs.writeShellScriptBin "ifrl-bazel" ''
  exec ${pkgs.bash}/bin/bash ${../.}/ci/bazel.sh "$@"
''
