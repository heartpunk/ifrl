{ pkgs, python }:
let
  angrBazel = import ./angr/bazel.nix { inherit pkgs; };
  angrTools = pkgs.runCommand "ifrl-angr-buildbuddy-tools" { } ''
    tools="$out/share/ifrl/angr"
    mkdir -p "$tools"
    ln -s ${pkgs.stdenv.cc} "$tools/cc"
    ln -s ${pkgs.rustc} "$tools/rust"
    ln -s ${pkgs.cargo} "$tools/cargo"
    ln -s ${pkgs.lib.getLib pkgs.z3} "$tools/z3"
    ln -s ${angrBazel.cffiPython} "$tools/cffi"
    ln -s ${angrBazel.protobufPython} "$tools/protobuf"
  '';
in
rec {
  buildbuddyWorkerImage = pkgs.dockerTools.buildLayeredImage {
    name = "ifrl-buildbuddy-worker";
    tag = "runtime";
    # Keep the flake store paths used by Lean and extraction actions.
    contents = [
      python
      pkgs.lean
      pkgs.stdenv.cc.cc.lib
      pkgs.bash
      pkgs.coreutils
      # Native Bazel actions use the same pinned Nix store paths as the client.
      angrTools
      # The executor runs as UID 0 without USER or LOGNAME.
      pkgs.dockerTools.fakeNss
    ];
    extraCommands = ''
      mkdir -p usr/bin bin tmp
      chmod 1777 tmp
      ln -s ${pkgs.coreutils}/bin/env usr/bin/env
      ln -sfn bash bin/sh
      ln -s ${pkgs.lean}/bin/lean bin/lean
    '';
    config = {
      Env = [ "PATH=/bin:/usr/bin" ];
      Cmd = [ "/bin/bash" ];
      Labels."org.opencontainers.image.source" = "https://github.com/heartpunk/ifrl";
    };
  };
  publishBuildbuddyWorker = let
    # Trust only the local archive produced by the package above.
    policy = pkgs.writeText "ifrl-worker-copy-policy.json" (builtins.toJSON {
      default = [ { type = "reject"; } ];
      transports.docker-archive."" = [ { type = "insecureAcceptAnything"; } ];
    });
  in pkgs.writeShellApplication {
    name = "publish-buildbuddy-worker";
    runtimeInputs = [ pkgs.coreutils pkgs.skopeo ];
    text = ''
      if (( $# > 2 )); then
        echo 'usage: publish-buildbuddy-worker [GHCR_REPOSITORY [TAG]]' >&2
        exit 2
      fi
      repository="''${1:-ghcr.io/heartpunk/ifrl-buildbuddy-worker}"
      if [[ ! "$repository" =~ ^ghcr\.io/[a-z0-9._-]+(/[a-z0-9._-]+)+$ ]]; then
        echo 'expected a GHCR repository without a tag or digest' >&2
        exit 2
      fi
      archive=${buildbuddyWorkerImage}
      tag="''${2:-buildbuddy-nix-$(basename "$archive" | cut -d- -f1)}"
      if [[ ! "$tag" =~ ^[a-zA-Z0-9_][a-zA-Z0-9._-]{0,127}$ ]]; then
        echo 'invalid image tag' >&2
        exit 2
      fi
      scratch=$(mktemp -d)
      trap 'rm -rf "$scratch"' EXIT
      digest_file="$scratch/digest"
      if [[ -n "''${GHCR_TOKEN:-}" ]]; then
        : "''${GHCR_USERNAME:?GHCR_USERNAME is required with GHCR_TOKEN}"
        export REGISTRY_AUTH_FILE="$scratch/auth.json"
        printf '%s' "$GHCR_TOKEN" | skopeo login --username "$GHCR_USERNAME" --password-stdin ghcr.io >&2
        unset GHCR_TOKEN
      fi
      skopeo --policy ${policy} copy --format v2s2 --digestfile "$digest_file" \
        "docker-archive:$archive" "docker://$repository:$tag" >&2
      digest=$(cat "$digest_file")
      if [[ ! "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
        echo 'registry did not return an image digest' >&2
        exit 1
      fi
      printf '%s@%s\n' "$repository" "$digest"
    '';
  };
}
