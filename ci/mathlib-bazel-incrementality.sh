#!/usr/bin/env bash
set -Eeuo pipefail

: "${BUILDBUDDY_API_KEY:?BUILDBUDDY_API_KEY is required for Mathlib incremental validation}"
: "${IFRL_BUILDBUDDY_IMAGE:?IFRL_BUILDBUDDY_IMAGE is required for Mathlib incremental validation}"

target="//bazel/lean/mathlib:mathlib"
temp_root="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
auth_rc="$(mktemp "$temp_root/buildbuddy.XXXXXX")"
probe_dir="$(mktemp -d "$temp_root/mathlib-incrementality.XXXXXX")"
active_file=""
active_backup=""
active_mode=""
probe_bases=()

restore_active_file() {
    if [[ -n "$active_file" ]]; then
        chmod u+w "$active_file" || true
        cp -- "$active_backup" "$active_file" || true
        chmod "$active_mode" "$active_file" || true
        rm -f -- "$active_backup"
        active_file=""
        active_backup=""
        active_mode=""
    fi
}

cleanup() {
    restore_active_file
    for output_base in "${probe_bases[@]}"; do
        bazel --bazelrc="$auth_rc" --output_base="$output_base" shutdown >/dev/null 2>&1 || true
    done
    rm -f -- "$auth_rc"
    rm -rf -- "$probe_dir"
}
trap cleanup EXIT

umask 077
printf 'build:buildbuddy --remote_header=x-buildbuddy-api-key=%s\nbuild:buildbuddy --bes_header=x-buildbuddy-api-key=%s\n' \
    "$BUILDBUDDY_API_KEY" "$BUILDBUDDY_API_KEY" > "$auth_rc"
unset BUILDBUDDY_API_KEY

startup_flags=("--bazelrc=$auth_rc")
build_flags=(
    --config=buildbuddy
    --remote_download_outputs=minimal
    "--remote_default_exec_properties=container-image=docker://$IFRL_BUILDBUDDY_IMAGE"
)

select_probe() {
    local name="$1"
    active_output_base="$probe_dir/bazel-$name"
    probe_bases+=("$active_output_base")
    startup_flags=("--bazelrc=$auth_rc" "--output_base=$active_output_base")
}

resolve_source_root() {
    select_probe no-op
run_probe no-op
assert_modules "$probe_dir/no-op.exec.json"

select_probe comment-only
run_probe comment-warmup
assert_modules "$probe_dir/comment-warmup.exec.json"
resolve_source_root
comment_source="$source_root/Mathlib/Data/List/GetD.lean"
begin_edit "$comment_source"
printf '\n/- IFRL Mathlib incremental comment probe %s.%s -/\n' \
    "${GITHUB_RUN_ID:-manual}" "${GITHUB_RUN_ATTEMPT:-1}" >> "$comment_source"
run_probe comment-only
assert_modules "$probe_dir/comment-only.exec.json" "Mathlib.Data.List.GetD"
restore_edit

select_probe public-declaration
run_probe public-declaration-warmup
assert_modules "$probe_dir/public-declaration-warmup.exec.json"
resolve_source_root
declaration_source="$source_root/Mathlib/Analysis/SpecialFunctions/Pow/Complex.lean"
if [[ ! -f "$declaration_source" ]]; then
    echo "Expected Mathlib source file was not found below $source_root" >&2
    exit 1
fi
begin_edit "$declaration_source"
printf '\n\ntheorem IFRLMathlibBazelIncrementalProbe : (0 : Nat) = 0 := rfl\n' \
    >> "$declaration_source"
run_probe public-declaration
assert_modules "$probe_dir/public-declaration.exec.json" \
    "Mathlib.Analysis.SpecialFunctions.Pow.Complex" \
    "Mathlib.Analysis.SpecialFunctions.Pow.Real"
restore_edit
echo "Mathlib incremental compiler action sets matched the captured import graph."

run_probe stock-output --remote_download_regex='.*Mathlib/.*\.(olean|olean\.server|olean\.private|ir\.sig|ir)$'
assert_stock_outputs
