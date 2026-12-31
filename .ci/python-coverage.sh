#!/usr/bin/env bash
set -euo pipefail

exec bash "${IFRL_CI_ROOT:-.}/ci/bazel-coverage.sh" \
  --instrumentation_filter='^//(:|bazel/ixyk/tools)' \
  //bazel/ixyk/tools:reapi_test //tests:all
