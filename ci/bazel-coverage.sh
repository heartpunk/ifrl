#!/usr/bin/env bash
# Select the pinned Nix interpreter in the caller's MODULE.bazel. Only export
# LCOV, never a build event log, credential rc or the raw gRPC diagnostics.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export IFRL_BUILDBUDDY_IMAGE=${IFRL_BUILDBUDDY_IMAGE:-ghcr.io/heartpunk/ifrl-buildbuddy-worker@sha256:88a4fcdbf79f1954f3ad51ac9e69b29e0f86e8866ddba60ea3cf758d7963cb7d}
output=$(env -u BUILDBUDDY_API_KEY -u BUILDBUDDY_AUTH_RC bazel info output_path)
report=$output/_coverage/_coverage_report.dat
marker=$(mktemp)
trap 'rm -f -- "$marker"' EXIT

runtime=()
for name in IFRL_NIX_PYTHON_ROOT IFRL_NIX_PYTHON_RUNTIME IFRL_ANGR_ENVIRONMENT; do
  if [[ -n ${!name:-} ]]; then runtime+=("--repo_env=$name"); fi
done
bash "$root/bazel.sh" coverage --extra_toolchains=@ci_coverage_runtime//:toolchain \
  ${runtime[@]+"${runtime[@]}"} \
  --@rules_python//python/config_settings:bootstrap_impl=script \
  --combined_report=lcov --strategy=CoverageReport=local --remote_download_outputs=all \
  --nocache_test_results "$@"
if [[ ! -s $report ]] || ! python3 -c \
    'import os, sys; sys.exit(os.stat(sys.argv[1]).st_mtime_ns <= os.stat(sys.argv[2]).st_mtime_ns)' \
    "$report" "$marker" || ! grep -q '^SF:' "$report" || ! grep -q '^DA:' "$report"; then
  echo 'Expected fresh LCOV data from this Bazel coverage invocation' >&2
  exit 1
fi
mkdir -p ci-reports/bazel-coverage
cp "$report" ci-reports/bazel-coverage/coverage.lcov
