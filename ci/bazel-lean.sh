#!/usr/bin/env bash
# Preserve the original Lean launcher interface, including TRUSTED_BUILD.
set -euo pipefail
exec bash "$(dirname "${BASH_SOURCE[0]}")/bazel.sh" test "$@"
