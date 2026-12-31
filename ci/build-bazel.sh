#!/usr/bin/env bash
set -euo pipefail

shell=${1:?expected Nix shell}
shift
exec bash "$(dirname "${BASH_SOURCE[0]}")/bazel.sh" --nix-shell "$shell" \
  build --remote_download_outputs=minimal "$@"
