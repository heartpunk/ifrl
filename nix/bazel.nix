{ pkgs }:
let
  version = "9.2.0";
  darwinArch = if pkgs.stdenv.hostPlatform.isAarch64 then "arm64" else "x86_64";
  darwinHashes = {
    arm64 = "sha256-3UZjUqPk01gbiJh0DuH/IIhmzL4l+NNnxdy5UCGVh+Y=";
    x86_64 = "sha256-FMm8sBMDs4GS4OKJUFHBvPGb+J1+QW9a7utItrYkz78=";
  };
in
if pkgs.stdenv.isDarwin then pkgs.stdenvNoCC.mkDerivation {
  pname = "bazel";
  inherit version;
  src = pkgs.fetchurl {
    url = "https://github.com/bazelbuild/bazel/releases/download/${version}/bazel-${version}-darwin-${darwinArch}";
    hash = darwinHashes.${darwinArch};
  };
  dontUnpack = true;
  dontFixup = true;
  installPhase = ''
    install -Dm755 "$src" "$out/bin/bazel"
  '';
} else pkgs.bazel_9
