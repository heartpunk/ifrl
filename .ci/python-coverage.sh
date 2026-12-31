#!/usr/bin/env bash
set -euo pipefail

bash "${IFRL_CI_ROOT:-.}/ci/bazel-coverage.sh" \
  --nobuild_tests_only --lockfile_mode=error \
  --instrumentation_filter='^//(:|bazel/ixyk/tools|tests:coverage_child$)' \
  //bazel/ixyk/tools:reapi_test //tests:all

# Require executed branches from a child interpreter, not just discovered files.
awk -F: '
  /^SF:/ { child = ($0 ~ /tests\/coverage_child[.]py$/); reapi = ($0 ~ /tools\/reapi[.]py$/) }
  /^BRH:/ && child && $2 >= 2 { subprocess = 1 }
  /^LH:/ && reapi && $2 > 0 { launcher = 1 }
  END { exit !(subprocess && launcher) }
' ci-reports/bazel-coverage/coverage.lcov || {
  echo 'Expected REAPI line coverage and both branches in the child Python interpreter' >&2
  exit 1
}
