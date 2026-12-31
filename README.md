# IFRL

**Suite rule — follow `main`. Only native lockfiles pin revisions.**

Merge IFRL first. Once the change is on `main`, update consumers using
`heartpunk/ifrl/.github/workflows/suite-baselines.yml@main`,
`baseline-ref: main` and `github:heartpunk/ifrl/main`. Use `main` for all
other suite references too. Refresh the locks regularly with the package
manager, for example `nix flake update ifrl`. Review the resulting lockfile
diff and verify the consumers. See [AGENTS.md](AGENTS.md).

IFRL is the shared home for the suite's Nix dependency definitions and Bazel
worker/REAPI execution machinery.

## Extraction boundary

- `flake.nix` is the common Nix dependency flake. The current suite-wide
  nixpkgs pin is shared here.
- `MODULE.bazel` publishes the shared worker extensions and rules to Bazel
  clients as a shared dependency.
- `nix/clients/<client>/` preserves each client's current Nix layer and lock
  data. These profiles intentionally remain divergent during this extraction.
- `bazel/ixyk/` preserves IXYK's local and clustered NativeLink REAPI worker
  setup.
- `bazel/wruh/` preserves Wruh's Bazel wrapper, dependency extensions, and
  remote artifact action support.
- IXYK and Wruh load their shared Python/native dependency extensions and
  Wruh's artifact action rule from this Bazel module; client module graphs and
  target graphs remain local.
- Client `MODULE.bazel`, lockfiles, BUILD files, and target graphs remain in
  their client repositories. Client Nix closures are inputs to the IFRL worker
  interface; the extraction does not assume a single Bazel configuration.

The profile copies are an extraction draft. They preserve current differences
so the suite can perform a later, focused unification and validation pass.

## BuildBuddy

IFRL publishes a shared Nix worker image with the pinned Lean and Angr
toolchains. The [image workflow](.github/workflows/buildbuddy-worker.yml)
reports the immutable GHCR digest. Use the same launcher in developer shells
and CI. Keep the existing `build:buildbuddy` remote and BES headers in a
private local Bazel RC. Point `BUILDBUDDY_AUTH_RC` at that file. A caller
without a credential runs locally by default.

```sh
export BUILDBUDDY_AUTH_RC="$HOME/.bazelrc"
bash ci/bazel.sh --nix-shell .#default test //bazel/native_smoke:link_test
nix develop --command python3 tests/buildbuddy_probe.py --remote
```

Use `IFRL_BUILDBUDDY_IMAGE` to select a different worker by digest. The
launcher supplies cache compression and per-invocation gRPC, execution and
JSON profile paths. These files may contain sensitive data. They are kept in
a private temporary directory and removed on exit. The probe verifies the
effective flags and endpoints. Its remote mode requires one real uncached
action and a remote cache hit in a fresh output base. Chunking stays off
unless `IFRL_BUILDBUDDY_CHUNKING=true`. Confirm both the pinned Bazel client's
support and the server's capabilities before opting in. Run the remote
probe with `IFRL_BUILDBUDDY_CHUNKING=true` to verify a 5 MiB local output
upload via SpliceBlob, then a cold remote action and cache hit with
SplitBlob downloads. Only counts are printed.

## Reusable checks

Use `@main` for shared actions and workflows and `baseline-ref: main`.
Run on `pull_request`, `merge_group` and pushes to main without path filters.
Use `suite-baselines.yml` for mixed projects or call `lean-baseline.yml` and
`python-baseline.yml` directly. Keep `actions-audit.yml` for direct callers.
GitHub resolves the workflow from `@main` once. Checkout of IFRL's scripts
uses `job.workflow_repository` and `job.workflow_sha` from that run. The
project checkout still uses the PR, merge group, or push revision.
Pass only the named `BUILDBUDDY_API_KEY` secret for remote execution.

Every call to the Lean baseline starts the ordinary build, built-in Lake
lint, and `lake check --paranoid` in parallel. There is no opt-out for
lint or replay. Existing callers can still pass `lean-check-lint` or
`check-lint`. Both values are ignored. Omit them in new calls.
Supply the project's Lake configuration and default targets. Projects
with dependencies must commit their Lake manifest.
The existing independent Bazel replay compares the six kernel verdicts
and axiom footprint where a source profile exists. The comparison waits
only for those two replays. Lint and replay receive no build credentials.
Do not call the paranoid workflow a second time from a consumer that
already uses the Lean baseline.

- Enable bazel on the Lean workflow or suite. The project hook `.ci/lean.sh`
  calls `bash "$IFRL_CI_ROOT/ci/bazel.sh" test` with its own targets and
  platform options. Install `nix/bazel-ci.nix` alongside the caller's pinned
  Bazel for the equivalent `ifrl-bazel` command.
- Enable `python-bazel` on the suite or bazel on the Python workflow. Declare
  `ci_coverage_runtime` as in `MODULE.bazel` and provide `IFRL_NIX_PYTHON_ROOT`
  pointing at a Linux x86-64 Nix Python 3.12 environment with coverage.py.
  The `.ci/python-coverage.sh` hook calls `ci/bazel-coverage.sh` from the
  IFRL checkout. Select source targets with `--instrumentation_filter`.
  The Python gate requires independent lint and coverage to finish. Scheduled
  mutation testing retains its own budget and reports.
- On IFRL's two pinned Nix images, Bazel's downloaded JDK lacks its standard
  loader. For coverage, the client runs the Java toolchain and the test
  actions that launch the Java LCOV merger. BuildBuddy still handles
  compatible actions and the cache. Ordinary tests and custom worker images
  retain the configured execution strategies.
- Set `IFRL_BUILDBUDDY_MODE` to remote to require a credential on trusted
  events or local to disable remote execution. The default auto uses a
  credential when available. `require-buildbuddy` makes remote execution
  mandatory for trusted Lean builds. `local-only` (`python-local-only`
  in the suite for Python) withholds credentials on incompatible platforms.
  Forks, Dependabot and merge groups always follow the local path.

Every opted-in hook must complete a nonempty Bazel build or test set. The
launcher checks the private event stream from every invocation, including
cached test summaries, then removes the streams. Each verified invocation
reports the number of targets, tests, actions, remote executions and remote
cache hits. Missing or incomplete runner metrics are marked `unavailable`.
Selecting a BuildBuddy profile alone does not establish remote execution.
A Python hook must include coverage even when it also tests uninstrumented
targets. Python lint uses
`lint_sources` from `.ci/python.json` when provided, otherwise `sources`.

When retaining a legacy check name, make its final job run with `always()`
and explicitly require both success and `verified=true` from each called
baseline. Confirm exact GitHub check identities and results on a hosted
run before changing branch policy.

## Shared Angr runtime

`overlays.angr` applies IFRL's Angr and PyVEX fixes to a Nixpkgs import.
IFRL uses this overlay for `packages.<system>.angr-python` and its development
shell. Clients can reuse that package directly, or include the overlay when
they need to construct a Python environment from the same Nixpkgs input. Patch
files link to their upstream changes and should be removed once the pinned
dependencies include the fixes.

## Suite source-reference audit

`ci/suite_refs.py` accepts explicit checkout roots, finds Nix, Bazel, Lake,
Lean toolchain, and workflow files below them, extracts source references, and
compares the resolved revisions and declared selectors. Run it in the IFRL
development shell so Nix, Bazel, and Lean syntax use the flake-provided
ast-grep and experimental Lean grammar:

```sh
nix develop --command python3 ci/suite_refs.py \
  --repo ifrl=/path/to/ifrl \
  --repo ayxg=/path/to/ayxg \
  --repo ixyk=/path/to/ixyk \
  --repo wruh=/path/to/wruh \
  --repo utem=/path/to/utem \
  --repo ufda=/path/to/ufda
```

The roots are explicit; the audit discovers build files within each selected
checkout and does not search the machine for repositories. Its discovery,
extraction, and comparison phases are separate. The in-memory records use
Dublin Core terms for document metadata and PROV-O terms for entity derivation
and activity inputs/outputs. Findings distinguish mismatches from sources that
the current static extraction cannot resolve.

## Source snapshots

The profile files were copied from these source revisions (client-specific
Bazel modules and target graphs were not copied):

| Profile | Source revision |
| --- | --- |
| IXYK | `2aac3608ff23` |
| WRUH | `48ddcd116b8f` |
| AYXG | `051368767f23` |
| AKVI | `96ae1b531556` |
| TMVM | `1c3d72e59e83` |
| IZOM | `9042b60` |
