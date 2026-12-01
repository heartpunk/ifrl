#!/usr/bin/env bash
set -euo pipefail

fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
cd "$fixture"

mkdir Imports
cat > lakefile.toml <<'EOF'
name = "import-check"
defaultTargets = ["Imports"]

[[lean_lib]]
name = "Imports"
globs = ["Imports.*"]
EOF
cat > Imports.lean <<'EOF'
module
public import Imports.Narrow
public import Imports.Umbrella
EOF
cat > Imports/Required.lean <<'EOF'
module
public def required : Nat := 7
EOF
cat > Imports/Extra.lean <<'EOF'
module
public def extra : Nat := 11
EOF
cat > Imports/Umbrella.lean <<'EOF'
module
public import Imports.Required
public import Imports.Extra
EOF
cat > Imports/UmbrellaClient.lean <<'EOF'
module
import Imports.Umbrella
def both : Nat := required + extra
EOF
cat > Imports/Narrow.lean <<'EOF'
module
import Imports.Required
def narrow : Nat := required
EOF
cat > Imports/Overbroad.lean <<'EOF'
module
import Imports.Umbrella
def overbroad : Nat := required
EOF
cat > Imports/Unused.lean <<'EOF'
module
import Imports.Extra
def independent : Nat := 3
EOF

lake build
lake shake --keep-public --gh-style

assert_import_diagnostics() {
  local module=$1 status=0 diagnostic
  shift
  lake shake --keep-public --gh-style "$module" > shake.log 2>&1 || status=$?
  if [[ $status != 1 ]]; then
    cat shake.log >&2
    echo "Expected import diagnostics for $module, got exit $status" >&2
    return 1
  fi
  for diagnostic in "$@"; do
    if ! grep -Fq -- "$diagnostic" shake.log; then
      cat shake.log >&2
      echo "Expected $module to report $diagnostic" >&2
      return 1
    fi
  done
}

assert_import_diagnostics Imports.Overbroad \
  'remove #[import Imports.Umbrella]' 'add #[import Imports.Required]'
assert_import_diagnostics Imports.Unused 'remove #[import Imports.Extra]'
