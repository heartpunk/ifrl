#!/usr/bin/env bash
# Single entry for ordinary CI and developer builds. The caller owns the graph.
set +x
set -euo pipefail
umask 077

die() { echo "ifrl-bazel: $1" >&2; exit 2; }
key=${BUILDBUDDY_API_KEY:-}
auth=${BUILDBUDDY_AUTH_RC:-}
unset BUILDBUDDY_API_KEY BUILDBUDDY_AUTH_RC
mode=${IFRL_BUILDBUDDY_MODE:-auto}
case "$mode" in
  auto|remote|local) ;;
  *) die 'expected IFRL_BUILDBUDDY_MODE=auto, local or remote' ;;
esac

# Workflow expressions withhold credentials before this program starts.
# Enforce the same boundary on direct calls, even with remote mode requested.
trusted_event() {
  [[ ${GITHUB_REPOSITORY:-} == heartpunk/* && -n ${GITHUB_ACTOR:-} && $GITHUB_ACTOR != 'dependabot[bot]' ]] || return 1
  case ${GITHUB_EVENT_NAME:-} in
    push) [[ ${GITHUB_REF:-} == refs/heads/main ]] || return 1 ;;
    pull_request) ;;
    *) return 1 ;;
  esac
  jq -e '.repository.owner.id == 114833 and .repository.id != null and
    .repository.full_name == env.GITHUB_REPOSITORY and
    (env.GITHUB_EVENT_NAME == "push" or
     (.pull_request.head.repo.id == .repository.id and
      .pull_request.head.repo.full_name == .repository.full_name and
      (.pull_request.user.login | type == "string" and length > 0 and . != "dependabot[bot]")))' \
    "${GITHUB_EVENT_PATH:?}" >/dev/null || {
      [[ $? == 1 ]] || die 'could not verify the GitHub event'
      return 1
    }
}
if [[ ${GITHUB_ACTIONS:-} == true ]] && ! trusted_event; then
  mode=local
elif [[ ${TRUSTED_BUILD:-false} == true ]]; then
  [[ $mode != local ]] || die 'required remote execution conflicts with local mode'
  mode=remote
fi
if [[ $mode == local ]]; then
  key='' auth=''
elif [[ -z $key && -z $auth && $mode == remote ]]; then
  die 'trusted remote build requires BUILDBUDDY_API_KEY or BUILDBUDDY_AUTH_RC'
fi

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ifrl-bazel.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ -n $key ]]; then
  [[ $key =~ ^[a-zA-Z0-9_./+=-]+$ ]] || die 'invalid BuildBuddy key format'
  auth=$scratch/auth.bazelrc
  printf 'build:buildbuddy --remote_header=x-buildbuddy-api-key=%s\nbuild:buildbuddy --bes_header=x-buildbuddy-api-key=%s\n' \
    "$key" "$key" > "$auth"
  unset key
fi
if [[ -n $auth ]]; then
  [[ -f $auth && -r $auth ]] || die 'unreadable BuildBuddy auth rc'
fi

# Activate the caller's Nix shell only after removing the key from the environment.
prefix=()
if [[ ${1:-} == --nix-shell ]]; then
  prefix=(nix develop "${2:-.}" --no-update-lock-file --command)
  shift 2
fi

# A successful no-op project hook must not satisfy an opted-in baseline.
if [[ ${1:-} == hook ]]; then
  case ${2:-} in
    .ci/lean.sh|.ci/native.sh|.ci/python-coverage.sh) ;;
    *) die 'unknown project hook' ;;
  esac
  export IFRL_CI_ROOT=$root IFRL_BAZEL_RECEIPT=$scratch/completed
  mkdir "$IFRL_BAZEL_RECEIPT"
  if [[ -n $auth ]]; then export BUILDBUDDY_AUTH_RC=$auth; fi
  ${prefix[@]+"${prefix[@]}"} bash -euo pipefail "$2"
  python3 -I "$root/ci/bazel_receipt.py" "$IFRL_BAZEL_RECEIPT" "$2" || die 'incomplete project hook'
  exit 0
fi

startup=()
while [[ ${1:-} == --* ]]; do
  case $1 in
    --batch|--host_jvm_args=*|--output_base=*|--output_user_root=*|--max_idle_secs=*) startup+=("$1") ;;
    *) die 'unexpected startup flag' ;;
  esac
  shift
done
command=${1:-}
case "$command" in
  build|test|coverage) shift ;;
  *) die 'usage: ifrl-bazel [startup flags] build|test|coverage [options] targets...' ;;
esac
targets=false
requested=()
receipts=${IFRL_BAZEL_RECEIPT:-}
if [[ ${GITHUB_ACTIONS:-} == true && -z $receipts ]]; then
  receipts=$scratch/completed
  mkdir "$receipts"
fi
for arg in "$@"; do
  case "$arg" in
    --nobuild|--build=false|--build=0|--config=buildbuddy*|--remote_header*|--bes_header*|--remote_cache=*|--remote_executor=*|--bes_backend=*|--remote_grpc_log=*|--execution_log_*=*|--profile=*|--announce_rc*)
      die 'caller attempted to override a managed Bazel option' ;;
    --build_event_json_file*)
      [[ -z $receipts ]] || die 'the baseline owns its private Bazel event stream' ;;
    --target_pattern_file=*|--target_query=*) targets=true ;;
    //*|:*) targets=true; requested+=("$arg") ;;
    -*) ;;
    *) targets=true ;;
  esac
done
[[ $targets == true ]] || die 'expected at least one Bazel target'

flags=()
if [[ -n $auth ]]; then
  lean_image=ghcr.io/heartpunk/ifrl-buildbuddy-worker@sha256:5e8c35447874a7736ac3d60631fd9ec8a207df471e734f90d7035112f7c76176
  native_image=ghcr.io/heartpunk/ifrl-buildbuddy-worker@sha256:88a4fcdbf79f1954f3ad51ac9e69b29e0f86e8866ddba60ea3cf758d7963cb7d
  default_image=$lean_image
  if [[ $command == coverage ]]; then default_image=$native_image; fi
  image=${IFRL_BUILDBUDDY_IMAGE:-$default_image}
  [[ $image =~ ^[a-z0-9._:/-]+@sha256:[0-9a-f]{64}$ ]] || die 'worker image requires an immutable digest'
  profile=$root/bazel/buildbuddy.bazelrc
  # IFRL's own workspace already imports this exact file.
  if [[ ! .bazelrc -ef "$root/.bazelrc" ]]; then startup+=("--bazelrc=$profile"); fi
  if [[ $auth == "${HOME:-}/.bazelrc" ]]; then startup+=(--nohome_rc); fi
  startup+=("--bazelrc=$auth")
  flags+=(--config=buildbuddy "--remote_default_exec_properties=container-image=docker://$image"
    "--remote_grpc_log=$scratch/bazel-remote-grpc.log"
    "--execution_log_compact_file=$scratch/execution_log.binpb.zst"
    "--profile=$scratch/ifrl-profile.json.gz")
  if [[ $command == coverage && ( $image == "$lean_image" || $image == "$native_image" ) ]]; then
    # These Nix images lack the ELF loader used by Bazel's downloaded JDK.
    # Each coverage TestRunner also launches the Java LCOV merger. Keep the
    # original merger and use the client for these actions only. Ordinary
    # tests, other actions and alternate worker images retain their strategies.
    for action in JavaToolchainCompileClasses JavaToolchainCompileBootClasspath \
      Ijar JavaIjar JavaSourceJar Javac Turbine JavaDeployJar JavaResourceJar TestRunner; do
      flags+=("--strategy=$action=local")
    done
  fi
  case ${IFRL_BUILDBUDDY_CHUNKING:-false} in
    true) flags+=(--config=buildbuddy-chunking) ;;
    false) ;;
    *) die 'expected IFRL_BUILDBUDDY_CHUNKING=true or false' ;;
  esac
  echo 'ifrl-bazel: BuildBuddy profile selected'
else
  # Keep the ordinary caller rc (toolchains, architecture, repo_env) intact.
  flags+=(--remote_executor= --remote_cache= --bes_backend=)
  echo 'ifrl-bazel: local execution'
fi
if [[ $command == test || $command == coverage ]]; then
  flags+=(--strategy=RunfilesTree=local --test_output=errors)
fi
if [[ -n $receipts ]]; then
  # One stream per call. A failure swallowed by a hook leaves an unfinished
  # stream and still fails the gate, even if another invocation succeeded.
  events=$(mktemp "$receipts/$command.XXXXXXXX")
  printf '%s\0' ${requested[@]+"${requested[@]}"} > "$events.requested"
  flags+=("--build_event_json_file=$events")
fi
${prefix[@]+"${prefix[@]}"} bazel ${startup[@]+"${startup[@]}"} "$command" "${flags[@]}" "$@"
if [[ -n $receipts ]]; then
  mv "$events" "$events.done"
  if [[ -z ${IFRL_BAZEL_RECEIPT:-} ]]; then
    hook=.ci/native.sh
    if [[ $command == coverage ]]; then hook=.ci/python-coverage.sh; fi
    python3 -I "$root/ci/bazel_receipt.py" "$receipts" "$hook" || die 'incomplete CI invocation'
  fi
fi
