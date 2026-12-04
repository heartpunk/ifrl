#!/usr/bin/env bash
set -euo pipefail

profile=$(cd "$(dirname "${BASH_SOURCE[0]}")/../bazel" && pwd)/buildbuddy.bazelrc
if [[ -n ${BUILDBUDDY_API_KEY:-} ]]; then
  umask 077
  auth_rc=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/buildbuddy.XXXXXXXX")
  trap 'rm -f "$auth_rc"' EXIT
  printf 'build:buildbuddy --remote_header=x-buildbuddy-api-key=%s\nbuild:buildbuddy --bes_header=x-buildbuddy-api-key=%s\n' \
    "$BUILDBUDDY_API_KEY" "$BUILDBUDDY_API_KEY" > "$auth_rc"
  auth_rc_flag=$auth_rc
elif [[ -n ${BUILDBUDDY_AUTH_RC:-} ]]; then
  auth_rc_flag=$BUILDBUDDY_AUTH_RC
elif [[ ${TRUSTED_BUILD:-false} == true ]]; then
  echo 'Set the BUILDBUDDY_API_KEY Actions secret' >&2
  exit 1
fi
unset BUILDBUDDY_API_KEY
if [[ -n ${auth_rc_flag:-} ]]; then
  bazel --bazelrc="$profile" --bazelrc="$auth_rc_flag" test --config=buildbuddy \
    --remote_default_exec_properties=container-image=docker://ghcr.io/heartpunk/ifrl-buildbuddy-worker@sha256:5e8c35447874a7736ac3d60631fd9ec8a207df471e734f90d7035112f7c76176 \
    --strategy=RunfilesTree=local --test_output=errors "$@"
else
  exec bazel test --strategy=RunfilesTree=local --test_output=errors "$@"
fi
