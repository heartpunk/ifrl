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
    execution_root="$(bazel "${startup_flags[@]}" info execution_root)"
    source_root=""
    for candidate in "$execution_root"/external/*; do
        if [[ -f "$candidate/Mathlib/Data/List/GetD.lean" ]]; then
            source_root="$candidate"
            break
        fi
    done
    if [[ -z "$source_root" ]]; then
        echo "Could not locate the Mathlib source repository in $execution_root/external" >&2
        return 1
    fi
}

bazel_build() {
    local execution_log="$1"
    shift
    bazel "${startup_flags[@]}" build "${build_flags[@]}" \
        --repo_env=IFRL_LEAN_ARTIFACTS_CACHE_ONLY=1 \
        --execution_log_json_file="$execution_log" "$@" "$target"
}

run_probe() {
    local name="$1"
    shift
    local log="$probe_dir/$name.log"
    local execution_log="$probe_dir/$name.exec.json"
    echo "=== Mathlib BuildBuddy probe: $name ==="
    if ! bazel_build "$execution_log" "$@" 2>&1 | tee "$log"; then
        echo "Mathlib BuildBuddy probe failed: $name" >&2
        return 1
    fi
}

assert_modules() {
    local execution_log="$1"
    shift
    local -a expected=() actual=()
    if (( $# > 0 )); then
        mapfile -t expected < <(printf '%s\n' "$@" | sort -u)
    fi
    if [[ -s "$execution_log" ]]; then
        mapfile -t actual < <(
            jq -r '
                select(.mnemonic == "LeanModule")
                | select((.cacheHit // .cache_hit // false) != true)
                | (.listedOutputs // .listed_outputs // [])[]
                | select(test("/Mathlib/.*\\.olean$"))
                | sub("^.*Mathlib/"; "Mathlib/")
                | sub("\\.olean$"; "")
                | gsub("/"; ".")
            ' "$execution_log" \
                | sort -u
        )
    fi
    if [[ "${actual[*]}" != "${expected[*]}" ]]; then
        printf 'Unexpected Mathlib compiler actions in %s\n' "$execution_log" >&2
        printf 'expected: %s\n' "${expected[*]}" >&2
        printf 'actual:   %s\n' "${actual[*]}" >&2
        return 1
    fi
}

assert_stock_outputs() {
    local manifest="$probe_dir/bazel-stock-manifest"
    local count digest
    find "$execution_root/bazel-out" -type f \
        \( -path '*/Mathlib/*.olean' -o -path '*/Mathlib/*.olean.server' \
        -o -path '*/Mathlib/*.olean.private' -o -path '*/Mathlib/*.ir.sig' \
        -o -path '*/Mathlib/*.ir' \) -print0 \
        | sort -z \
        | while IFS= read -r -d '' file; do
            relative="Mathlib/${file#*/Mathlib/}"
            file_hash="$(sha256sum "$file" | cut -d ' ' -f1)"
            printf '%s  %s\n' "$file_hash" "$relative"
        done \
        | LC_ALL=C sort -k2 > "$manifest"
    count="$(wc -l < "$manifest")"
    if [[ "$count" != 8925 ]]; then
        echo "Expected 8,925 Bazel Mathlib compiler outputs, found $count" >&2
        return 1
    fi
    digest="$(sha256sum "$manifest" | cut -d ' ' -f1)"
    if [[ "$digest" != 3eca93ea8f8f0c4e33f4cc9672188ac01e70bf40c3bb205e443ad8a3ef213f8b ]]; then
        echo "Bazel Mathlib compiler outputs differ from the stock reference" >&2
        echo "expected stock fingerprint: 3eca93ea8f8f0c4e33f4cc9672188ac01e70bf40c3bb205e443ad8a3ef213f8b" >&2
        echo "actual Bazel fingerprint:   $digest" >&2
        return 1
    fi
    echo "All 8,925 Bazel Mathlib compiler outputs match the stock reference."
}

begin_edit() {
    active_file="$1"
    active_backup="$probe_dir/original.$(basename "$active_file")"
    active_mode="$(stat -c '%a' "$active_file")"
    cp -- "$active_file" "$active_backup"
    chmod u+w "$active_file"
}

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
restore_active_file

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
printf '\n\ntheorem IFRLMathlibBazelIncrementalProbe_%s_%s : (0 : Nat) = 0 := rfl\n' \
    "${GITHUB_RUN_ID:-manual}" "${GITHUB_RUN_ATTEMPT:-1}" >> "$declaration_source"
run_probe public-declaration
assert_modules "$probe_dir/public-declaration.exec.json" \
    "Mathlib.Analysis.SpecialFunctions.Pow.Complex" \
    "Mathlib.Analysis.SpecialFunctions.Pow.Real"
restore_active_file

echo "Mathlib incremental compiler action sets matched the captured import graph."

select_probe stock-output
run_probe stock-output --remote_download_regex='.*Mathlib/.*\.(olean|olean\.server|olean\.private|ir\.sig|ir)$'
resolve_source_root
assert_stock_outputs
