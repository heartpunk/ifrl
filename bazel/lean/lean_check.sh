#!/usr/bin/env bash
set -euo pipefail

runfiles=${RUNFILES_DIR:-${TEST_SRCDIR:-"$0.runfiles"}}
runfiles=$(cd "$runfiles" && pwd)
export LEAN_PATH="$runfiles/%{import_root}/imports"
export LEAN_SRC_PATH="$runfiles/%{import_root}/sources"
export LEAN_ABORT_ON_PANIC=1
lean='%{lean}'
export PATH="${lean%/*}:$PATH"
cd "$runfiles/${TEST_WORKSPACE:-_main}"
lean_command=("$lean")
if [[ -n '%{script}' ]]; then
  lean_command+=(--run "$runfiles/%{script}")
fi
if [[ '%{audit}' != 1 ]]; then
  exec "${lean_command[@]}" %{arguments} "$@"
fi

scratch=$(mktemp -d "${TEST_TMPDIR:-${TMPDIR:-/tmp}}/lean-check.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
"${lean_command[@]}" %{arguments} "$@" 2>&1 | tee "$scratch/audit.log"
while IFS= read -r line || [[ -n "$line" ]]; do
  if [[ "$line" =~ (^|[^[:alnum:]_])sorryAx([^[:alnum:]_]|$) ]]; then
    echo 'Proof audit found sorryAx' >&2
    exit 1
  fi
done < "$scratch/audit.log"
