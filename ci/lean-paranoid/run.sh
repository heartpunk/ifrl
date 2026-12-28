#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d "$RUNNER_TEMP/paranoid.XXXXXXXX")
token=$(cat /proc/sys/kernel/random/uuid)
echo "::stop-commands::$token"
trap 'echo "::$token::"' EXIT
if [[ $1 == lake ]]; then
  lake check --paranoid 2>&1 | tee "$scratch/lake.log"
  python3 -I "$here/verdict.py" lake "$scratch/lake.log" >> "$GITHUB_OUTPUT"
else
  prefix=$(lean --print-prefix)
  [[ "$(realpath "$prefix")" == "$ELAN_HOME"/toolchains/* ]]
  test "$("$prefix/bin/lean" --githash)" = 611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9
  curl -fsSL --retry 3 -o "$scratch/bazel" https://releases.bazel.build/9.2.0/release/bazel-9.2.0-linux-x86_64
  echo "7668a95db1250f12c40407251e4e203b4ec8bf39bc495d2f485b2d8c99048694  $scratch/bazel" | sha256sum -c -
  chmod +x "$scratch/bazel"
  python3 -I "$here/graph.py" "$PWD" "${GITHUB_REPOSITORY#*/}" "$DECLARATION" "$scratch/ws" "$prefix"
  cd "$scratch/ws"
  # The tools implement the bubblewrap boundary. Do not execute any caller rc,
  # BUILD or repository rules. Limit concurrent memory-heavy replays on hosted VMs.
  "$scratch/bazel" --batch --ignore_all_rc_files --output_user_root="$scratch/output" \
    build --spawn_strategy=local --jobs=2 --incompatible_autoload_externally= //:replay
  python3 -I "$here/verdict.py" bazel bazel-bin >> "$GITHUB_OUTPUT"
fi
