#!/usr/bin/env bash
# Analyze the exact isolated graph used by the independent replay. Do not
# execute its compiler, checker or export actions in the ordinary CI job.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ifrl-replay.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
python3 -I "$root/ci/lean-paranoid/graph.py" "$root/bazel/lean" ifrl '' \
  "$scratch/ws" "$scratch/unused-prefix"
cd "$scratch/ws"
bazel --batch --noworkspace_rc --nohome_rc --output_base="$scratch/output" \
  cquery --incompatible_autoload_externally= --jobs=1 --loading_phase_threads=1 \
  --remote_executor= --remote_cache= --bes_backend= //:replay
