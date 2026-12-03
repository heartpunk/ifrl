#!/usr/bin/env bash
set -euo pipefail

shell=$1
shift
startup_flags=()
build_flags=()
if [[ -n "${BUILDBUDDY_API_KEY:-}" ]]; then
  umask 077
  auth_rc=$(mktemp "$RUNNER_TEMP/buildbuddy.XXXXXX")
  trap 'rm -f "$auth_rc"' EXIT
  printf 'build:buildbuddy --remote_header=x-buildbuddy-api-key=%s\nbuild:buildbuddy --bes_header=x-buildbuddy-api-key=%s\n' \
    "$BUILDBUDDY_API_KEY" "$BUILDBUDDY_API_KEY" > "$auth_rc"
  startup_flags+=("--bazelrc=$auth_rc")
  build_flags+=(--config=buildbuddy --remote_download_outputs=minimal
    "--remote_default_exec_properties=container-image=docker://$IFRL_BUILDBUDDY_IMAGE")
fi
unset BUILDBUDDY_API_KEY

nix develop "$shell" --no-write-lock-file --command \
  bazel "${startup_flags[@]}" build "${build_flags[@]}" "$@"
