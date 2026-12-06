#!/usr/bin/env bash
set -euo pipefail

# A run-specific output makes an earlier upload unable to satisfy this check.
export IFRL_CACHE_CHECK="$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
path=$(nix build --no-link --print-out-paths --impure --expr '
  let flake = builtins.getFlake (toString ./.);
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
  in pkgs.writeText "ifrl-cache-check" (builtins.getEnv "IFRL_CACHE_CHECK")
')
store="local?root=$(mktemp -d "$RUNNER_TEMP/ifrl-cache-check.XXXXXXXX")"
nix copy --from "$ATTIC_CACHE_URL" --to "$store" "$path"
nix store verify --store "$store" --sigs-needed 1 "$path"
