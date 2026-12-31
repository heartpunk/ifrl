"""Exercise the real launcher and workflow gate without a build or a network."""

import json
import os
import re
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KEY = "offline-fixture-only"
BAZEL = r"""#!/usr/bin/env python3
import json, os, sys
from pathlib import Path

args = sys.argv[1:]
assert not os.environ.get("BUILDBUDDY_API_KEY")
assert not os.environ.get("BUILDBUDDY_AUTH_RC")
if args == ["info", "output_path"]:
    print(Path("output").resolve())
    sys.exit()
assert "offline-fixture-only" not in " ".join(args)
if "--config=buildbuddy" in args:
    config = [Path(x.split("=", 1)[1]) for x in args if x.startswith("--bazelrc=")]
    auth = config[-1]
    assert auth.stat().st_mode & 0o777 == 0o600
    expected = [
        "build:buildbuddy --" + name + "_header=x-buildbuddy-api-key=offline-fixture-only"
        for name in ("remote", "bes")
    ]
    assert auth.read_text().splitlines() == expected
    logs = [Path(x.split("=", 1)[1]) for x in args if x.startswith((
        "--remote_grpc_log=", "--execution_log_compact_file=", "--profile="))]
    assert len(logs) == 3 and len({p.parent for p in logs}) == 1
    for path in logs:
        assert path.parent.stat().st_mode & 0o777 == 0o700
        path.write_text("transient")
if "coverage" in args and "LCOV" in os.environ:
    report = Path("output/_coverage/_coverage_report.dat")
    report.parent.mkdir(parents=True, exist_ok=True)
    report.write_text(os.environ["LCOV"])
for arg in args:
    if arg.startswith("--build_event_json_file="):
        path = Path(arg.split("=", 1)[1])
        events = []
        if "EMPTY_GRAPH" not in os.environ:
            patterns = [s for s in args if s.startswith(("//", "-//"))]
            labels = [s for s in patterns if s.startswith("//")]
            if "//..." in patterns or "//:suite" in patterns:
                labels = ["//:one", "//:two"]
            if "SUBSTITUTE" in os.environ:
                labels = ["//:unrelated"]
            if "REWRITE" in os.environ:
                patterns = labels = ["//:unrelated"]
            event = {"id": {"pattern": {"pattern": patterns}},
                     "children": [{"targetConfigured": {"label": x}} for x in labels]}
            if "//:suite" in patterns:
                members = ["//:one", "//:two"]
                if "INCOMPLETE_SUITE" in os.environ:
                    members.append("//:missing")
                event["expanded"] = {"testSuiteExpansions": [
                    {"suiteLabel": "//:suite", "testLabels": members}
                ]}
            events.append(event)
            for label in labels:
                if label == os.getenv("DROP_CONFIG"):
                    continue
                target = {"label": label, "configuration": {"id": "fixture"}}
                test = "build" not in args
                events.append({"id": {"targetConfigured": {"label": label}},
                               "configured": {"testSize": "SMALL"} if test else {},
                               "children": [{"targetCompleted": target}]})
                if label != os.getenv("DROP_TARGET"):
                    events.append({"id": {"targetCompleted": target}, "completed": {"success": True}})
                if test and label != os.getenv("DROP_TEST"):
                    if "WRONG_CONFIG" in os.environ:
                        target = {"label": label, "configuration": {"id": "unrelated"}}
                    events.append({"id": {"testSummary": target},
                                   "testSummary": {"overallStatus": os.getenv("TEST_RESULT", "PASSED")}})
        if "UNFINISHED" not in os.environ:
            events.append({"finished": {"exitCode": {"name": "SUCCESS"}}})
        if "METRICS" in os.environ:
            events.extend({"buildMetrics": value} for value in json.loads(os.environ["METRICS"]))
        path.write_text("".join(json.dumps(event) + "\n" for event in events))
with open("calls", "a") as out:
    print(json.dumps(args), file=out)
sys.exit(int(os.environ.get("STATUS", 0)))
"""
NIX = r"""#!/usr/bin/env bash
set -euo pipefail
[[ -z ${BUILDBUDDY_API_KEY:-} ]]
[[ $1 == develop && $2 == '.#fixture' && $3 == --no-update-lock-file && $4 == --command ]]
shift 4
exec "$@"
"""


class Launcher(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.work = Path(work.name)
        (self.work / ".ci").mkdir()
        self.env = {
            "PATH": str(self.work) + os.pathsep + os.environ["PATH"],
            "HOME": str(self.work),
            "RUNNER_TEMP": str(self.work),
            "TMPDIR": str(self.work),
        }
        for name, body in (("bazel", BAZEL), ("nix", NIX)):
            script = self.work / name
            script.write_text(body)
            script.chmod(0o700)

    def invoke(self, *args, script="bazel.sh", status=0, **env):
        process = subprocess.run(
            ["bash", str(ROOT / "ci" / script), *args],
            env={**self.env, **env}, cwd=self.work, text=True, check=False, capture_output=True,
        )
        self.assertNotIn(KEY, process.stdout + process.stderr)
        self.assertEqual(status, process.returncode, process.stderr)
        self.assertFalse(list(self.work.glob("ifrl-bazel.*")))
        return process

    def last(self):
        return json.loads((self.work / "calls").read_text().splitlines()[-1])

    def event(self, kind, head=100, user="contributor"):
        self.env.update(
            GITHUB_ACTIONS="true", GITHUB_REPOSITORY="heartpunk/example",
            GITHUB_EVENT_NAME=kind, GITHUB_ACTOR="maintainer",
            GITHUB_REF="refs/heads/main", GITHUB_EVENT_PATH=str(self.work / "event"),
        )
        (self.work / "event").write_text(json.dumps({
            "repository": {"id": 100, "owner": {"id": 114833}, "full_name": "heartpunk/example"},
            "pull_request": {"head": {"repo": {"id": head, "full_name": "heartpunk/example"}}, "user": {"login": user}},
        }))

    def test_no_secret_and_local_mode(self):
        for env in ({}, {"BUILDBUDDY_API_KEY": KEY, "IFRL_BUILDBUDDY_MODE": "local"}):
            self.invoke("test", "//:target", **env)
            for flag in ("--remote_executor=", "--remote_cache=", "--bes_backend="):
                self.assertIn(flag, self.last())
            self.assertNotIn("--config=buildbuddy", self.last())

    def test_key_required_for_trusted_remote(self):
        self.event("pull_request")
        self.invoke("//:target", script="bazel-lean.sh", TRUSTED_BUILD="true", status=2)
        self.invoke("test", "//:target", TRUSTED_BUILD="true", IFRL_BUILDBUDDY_MODE="local", status=2)
        self.event("push")
        self.invoke("build", "//:target", IFRL_BUILDBUDDY_MODE="remote", status=2)
        self.assertFalse((self.work / "calls").exists())

    def test_invalid_trusted_event(self):
        self.event("pull_request")
        (self.work / "event").write_text("{")
        self.invoke("test", "//:target", BUILDBUDDY_API_KEY=KEY, status=2)
        self.assertFalse((self.work / "calls").exists())

    def test_untrusted_and_queue_events(self):
        for kind, head, user in [
            ("pull_request", 101, "contributor"), ("pull_request", 100, "dependabot[bot]"),
            ("merge_group", 100, "maintainer"), ("pull_request_target", 100, "maintainer"),
            ("pull_request", 100, ""),
        ]:
            self.event(kind, head, user)
            self.invoke("build", "//:target", BUILDBUDDY_API_KEY=KEY, TRUSTED_BUILD="true")
            self.assertIn("--remote_executor=", self.last())
        self.event("push")
        for env in ({"GITHUB_ACTOR": "dependabot[bot]"}, {"GITHUB_REF": "refs/heads/other"}, {"GITHUB_ACTOR": ""}):
            self.invoke("test", "//:target", BUILDBUDDY_API_KEY=KEY, **env)
            self.assertIn("--remote_executor=", self.last())

    def test_remote_nix_and_isolated_diagnostics(self):
        paths = set()
        image = "registry.local/image@sha256:" + "a" * 64
        for kind in ("pull_request", "push"):
            self.event(kind)
            self.invoke(".#fixture", "--config=angr", "//:target", script="build-bazel.sh",
                        BUILDBUDDY_API_KEY=KEY, IFRL_BUILDBUDDY_IMAGE=image)
            self.assertIn("--config=buildbuddy", self.last())
            self.assertNotIn("--config=buildbuddy-chunking", self.last())
            self.assertIn("--remote_default_exec_properties=container-image=docker://" + image, self.last())
            self.assertIn("--config=angr", self.last())
            paths.update(arg for arg in self.last() if arg.startswith("--profile="))
        self.assertEqual(len(paths), 2)
        self.invoke("build", "//:target", BUILDBUDDY_API_KEY=KEY, STATUS="13", status=13)

    def test_coverage_strategy_follows_worker_and_command(self):
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        lean, native = re.findall(r"IFRL_BUILDBUDDY_IMAGE: (\S+)", workflow)
        self.env["BUILDBUDDY_API_KEY"] = KEY
        for image in ("", lean, native):
            self.invoke("coverage", "//:unit", IFRL_BUILDBUDDY_IMAGE=image)
            flags = self.last()
            self.assertIn("--config=buildbuddy", flags)
            self.assertIn("--remote_default_exec_properties=container-image=docker://" + (image or native), flags)
            for action in ("JavaToolchainCompileClasses", "JavaToolchainCompileBootClasspath", "Javac", "TestRunner"):
                self.assertIn(f"--strategy={action}=local", flags)
            self.assertNotIn("--spawn_strategy=local", flags)
            self.assertNotIn("--strategy=PyCompile=local", flags)
        alternate = "registry.local/compatible@sha256:" + "a" * 64
        for command, image in (("test", lean), ("test", native), ("coverage", alternate)):
            self.invoke(command, "//:unit", IFRL_BUILDBUDDY_IMAGE=image)
            self.assertNotIn("--strategy=TestRunner=local", self.last())
            self.assertNotIn("--strategy=Javac=local", self.last())

    def test_verified_execution_counts(self):
        self.event("pull_request")
        self.env["BUILDBUDDY_API_KEY"] = KEY

        def histogram(*runners):
            return {"actionSummary": {"runnerCount": [{"name": k, "count": v} for k, v in runners]}}

        prefix = "ifrl-bazel: verified command=test targets=1 tests=1 "
        remote = histogram(("total", 5), ("internal", 2), ("remote", 2), ("remote cache hit", 1))
        for metrics, expected in [
            (remote, "actions=5 remote_actions=2 remote_cache_hits=1"),
            (histogram(("total", 1), ("remote cache hit", 1)), "actions=1 remote_actions=0 remote_cache_hits=1"),
            (histogram(("total", 1), ("local", 1)), "actions=1 remote_actions=0 remote_cache_hits=0"),
            (histogram(("total", 12), ("action cache hit", 54), ("internal", 7), ("local", 7)),
             "actions=12 remote_actions=0 remote_cache_hits=0"),
        ]:
            result = self.invoke("test", "//:unit", METRICS=json.dumps([metrics]))
            self.assertIn(prefix + expected, result.stderr.splitlines())
        for metrics in ([], [None], [{}], [remote, remote], [histogram(("remote", 4))],
                        [histogram(("total", 4), ("internal", 1))],
                        [histogram(("total", 4), ("action cache hit", 4))],
                        [histogram(("total", 1), ("remote", True))],
                        [histogram(("total", 1), ("remote", 1), ("remote", 1))],
                        [histogram(("total", 2), ("remote", 3), ("local", -1))],
                        [histogram(("total", 2), ("remote", KEY))]):
            result = self.invoke("test", "//:unit", METRICS=json.dumps(metrics))
            self.assertIn(prefix + "actions=unavailable remote_actions=unavailable remote_cache_hits=unavailable",
                          result.stderr.splitlines())
        result = self.invoke("test", "//:unit", METRICS=json.dumps([remote]), UNFINISHED="yes", status=2)
        self.assertNotIn("ifrl-bazel: verified", result.stderr)

    def test_developer_rc_and_opt_in(self):
        auth = self.work / ".bazelrc"
        auth.write_text("".join(
            f"build:buildbuddy --{name}_header=x-buildbuddy-api-key={KEY}\n"
            for name in ("remote", "bes")
        ))
        auth.chmod(0o600)
        self.invoke("--batch", "test", "--override_module=ifrl=/fixture", "//:target",
                    BUILDBUDDY_AUTH_RC=str(auth), IFRL_BUILDBUDDY_CHUNKING="true")
        for option in ("--batch", "--nohome_rc", "--config=buildbuddy-chunking",
                       "--override_module=ifrl=/fixture", "--strategy=RunfilesTree=local"):
            self.assertIn(option, self.last())
        self.assertTrue(auth.exists())

    def test_invalid_input(self):
        self.env["BUILDBUDDY_API_KEY"] = KEY
        for env in ({"BUILDBUDDY_API_KEY": "bad\nflag"}, {"IFRL_BUILDBUDDY_MODE": "yes"},
                    {"IFRL_BUILDBUDDY_IMAGE": "worker:latest"}, {"IFRL_BUILDBUDDY_CHUNKING": "1"}):
            self.invoke("build", "//:target", status=2, **env)
        for flag in ("--nobuild", "--remote_header=bad", "--profile=tracked", "--announce_rc",
                     "--remote_executor=other", "--config=buildbuddy-chunking"):
            self.invoke("build", flag, "//:target", status=2)
        self.invoke("build", "--config=angr", status=2)
        self.assertFalse((self.work / "calls").exists())

    def test_hook_requires_successful_bazel_command(self):
        hook = self.work / ".ci/lean.sh"
        for line in ("true", 'bash "$IFRL_CI_ROOT/ci/bazel.sh" coverage //:target',
                     'STATUS=8 bash "$IFRL_CI_ROOT/ci/bazel.sh" test //:target || true'):
            hook.write_text(line + "\n")
            self.invoke("hook", ".ci/lean.sh", status=2)
        hook.write_text('bash "$IFRL_CI_ROOT/ci/bazel.sh" test //:target\n')
        self.invoke("--nix-shell", ".#fixture", "hook", ".ci/lean.sh", BUILDBUDDY_API_KEY=KEY)
        self.assertIn("--config=buildbuddy", self.last())
        hook.rename(self.work / ".ci/native.sh")
        self.invoke("hook", ".ci/native.sh", BUILDBUDDY_API_KEY=KEY)
        self.assertIn("--config=buildbuddy", self.last())

    def test_hook_requires_nonempty_completed_events(self):
        for command in ("build", "test", "coverage"):
            hook = ".ci/python-coverage.sh" if command == "coverage" else ".ci/lean.sh"
            run = f'bash "$IFRL_CI_ROOT/ci/bazel.sh" {command} //:target\n'
            path = self.work / hook
            path.write_text(run)
            self.invoke("hook", hook)
            self.invoke("hook", hook, EMPTY_GRAPH="1", status=2)
            self.invoke("hook", hook, UNFINISHED="1", status=2)
            if command != "build":
                self.invoke("hook", hook, TEST_RESULT="NO_STATUS", status=2)
            path.write_text("STATUS=1 " + run.rstrip() + " || true\n" + run)
            self.invoke("hook", hook, status=2)
            path.write_text(run.rstrip() + " &\n" + run + "wait\n")
            self.invoke("hook", hook)

    def test_mixed_python_checks_still_require_coverage(self):
        hook = ".ci/python-coverage.sh"
        path = self.work / hook
        tests = 'bash "$IFRL_CI_ROOT/ci/bazel.sh" test //:cli\n'
        coverage = 'bash "$IFRL_CI_ROOT/ci/bazel.sh" coverage //:unit\n'
        path.write_text(tests)
        self.invoke("hook", hook, status=2)
        path.write_text(tests + coverage)
        self.invoke("hook", hook)
        path.write_text("TEST_RESULT=FAILED " + tests + coverage)
        self.invoke("hook", hook, status=2)

    def test_every_requested_target_must_complete(self):
        self.event("merge_group")
        for patterns in (["//:one", "//:two"], ["//..."], ["//:suite"]):
            self.invoke("test", *patterns)
            for missing in ("DROP_CONFIG", "DROP_TARGET", "DROP_TEST"):
                self.invoke("test", *patterns, status=2, **{missing: "//:two"})
            self.invoke("test", *patterns, WRONG_CONFIG="1", status=2)
            self.invoke("test", *patterns, REWRITE="1", status=2)
        self.invoke("test", "//:suite", INCOMPLETE_SUITE="1", status=2)
        self.invoke("test", "//:literal", SUBSTITUTE="1", status=2)
        self.invoke("build", "//:literal", SUBSTITUTE="1", status=2)
        self.invoke("test", "//other:all", SUBSTITUTE="1", status=2)
        self.invoke("test", "//other/...", SUBSTITUTE="1", status=2)

    def test_direct_main_sources_and_independent_lock_refresh(self):
        for selector, original, locked, valid in [
            ('branch="main"', {"ref": "main"}, "a" * 40, True),
            ('branch="main"', {"ref": "main"}, "b" * 40, True),
            ('branch="review"', {"ref": "main"}, "a" * 40, False),
            ('tag="main"', {"ref": "main"}, "a" * 40, False),
            ('commit="' + "a" * 40 + '"', {"ref": "main"}, "a" * 40, False),
            ('branch="main"', {"ref": "review"}, "a" * 40, False),
            ('branch="main"', {"rev": "a" * 40}, "a" * 40, False),
            ('branch="main"', {"ref": "main"}, "bad", False),
        ]:
            (self.work / "MODULE.bazel").write_text(
                'git_override(module_name="ifrl", remote="https://github.com/heartpunk/ifrl.git", '
                f'{selector})\n'
            )
            origin = {"owner": "heartpunk", "repo": "ifrl"}
            (self.work / "flake.lock").write_text(json.dumps({"root": "root", "nodes": {
                "root": {"inputs": {"ifrl": "ifrl_2"}},
                "ifrl": {"locked": {**origin, "rev": "c" * 40}},
                "ifrl_2": {"original": {**origin, **original}, "locked": {**origin, "rev": locked}},
            }}))
            result = subprocess.run(
                ["python3", "-I", str(ROOT / "ci/suite_refs.py"), "--ifrl-main"],
                cwd=self.work, env=self.env, capture_output=True, check=False,
            )
            self.assertEqual(result.returncode == 0, valid, result.stderr)

    def test_runner_follows_main_and_self_tests_the_event(self):
        workflows = ROOT / ".github/workflows"
        self.assertIn("baseline-ref: main", (workflows / "baselines.yml").read_text())
        for name in ("suite-baselines", "lean-baseline", "python-baseline"):
            source = (workflows / (name + ".yml")).read_text()
            self.assertIn("default: main", source.split("baseline-ref:\n", 1)[1].split("type: string", 1)[0])
            if name != "suite-baselines":
                self.assertIn('[[ "$BASELINE" == main ]]', source)
                self.assertIn('[[ $(git rev-parse HEAD) == "$GITHUB_SHA" ]]', source)
        for name in ("actions-audit", "lean-paranoid", "lean-baseline", "python-baseline"):
            source = (workflows / (name + ".yml")).read_text()
            self.assertIn("repository: ${{ job.workflow_repository }}", source)
            self.assertEqual(source.count("repository: ${{ job.workflow_repository }}"),
                             source.count("ref: ${{ job.workflow_sha }}"))
            self.assertNotIn("|| 'refs/heads/main'", source)

    def test_lean_lint_and_replay_run_independently(self):
        workflows = ROOT / ".github/workflows"
        baseline = (workflows / "lean-baseline.yml").read_text()
        suite = (workflows / "suite-baselines.yml").read_text()
        # Main-branch callers still supply these booleans. Accept either value
        # without letting it change the jobs graph or disable the lint step.
        for source, option in ((suite, "lean-check-lint"), (baseline, "check-lint")):
            inputs, jobs = source.split("\njobs:\n", 1)
            self.assertRegex(inputs, rf"\n      {option}:\n(?:        [^\n]+\n)*        type: boolean\n")
            self.assertNotIn("check-lint", jobs)
        audit, build = baseline.split("\n  audit:\n", 1)[1].split("\n  lean:\n", 1)
        self.assertIn("uses: ./.github/workflows/lean-paranoid.yml", audit)
        self.assertNotIn("secrets:", audit)
        self.assertNotIn("needs:", audit + build)
        self.assertNotIn("    if:", audit)
        shared = (workflows / "lean-paranoid.yml").read_text()
        lint, replay = shared.split("\n  lint:\n", 1)[1].split("\n  replay:\n", 1)
        replay = replay.split("\n  compare:\n", 1)[0]
        for job, mode in [(lint, "lint"), (replay, "lake")]:
            self.assertIn("MODE: " + mode, job)
            self.assertIn("steps: *lake-steps", job)
            self.assertNotIn("needs:", job)
            self.assertNotIn("    if:", job)
        self.assertIn("lake lint --builtin-only", shared)
        self.assertIn("lake check --paranoid", (ROOT / "ci/lean-paranoid/run.sh").read_text())
        self.assertNotIn("BUILDBUDDY_API_KEY", shared)

    def test_lint_tracks_unusual_paths_and_validates_bases(self):
        (self.work / ".ci/python.json").write_text(json.dumps({
            "sources": ["src"], "lint_sources": ["src", "tests"],
        }))
        git = self.work / "git"
        git.write_text(r"""#!/usr/bin/env bash
set -euo pipefail
case $1 in
  rev-parse) printf '%040d\n' 1 ;;
  fetch) [[ $5 == "$IFRL_LINT_BASE_SHA" ]] ;;
  ls-files|diff)
    echo "$1" > selection
    [[ " $* " == *' -z '* && " $*" == *' -- src tests' ]]
    printf 'src/two\nlines.py\0tests/test_λ.py\0src/data.txt\0' ;;
  *) exit 1 ;;
esac
""")
        git.chmod(0o700)
        ruff = self.work / "ruff"
        ruff.write_text(r"""#!/usr/bin/env bash
set -euo pipefail
[[ $1 == check && $2 == --isolated && $3 == -- && $# == 5 ]]
[[ $4 == $'src/two\nlines.py' && $5 == 'tests/test_λ.py' ]]
""")
        ruff.chmod(0o700)
        for event, base, selection in (
            ("workflow_dispatch", "", "ls-files"),
            ("push", "0" * 40, "ls-files"),
            ("merge_group", "a" * 40, "diff"),
            ("pull_request", "", None),
            ("merge_group", "0" * 40, None),
        ):
            result = subprocess.run(
                ["python3", str(ROOT / "ci/python.py"), "lint"], cwd=self.work,
                env={**self.env, "GITHUB_EVENT_NAME": event, "IFRL_LINT_BASE_SHA": base},
                check=False, capture_output=True,
            )
            self.assertEqual(result.returncode == 0, selection is not None, result.stderr)
            if selection is not None:
                self.assertEqual((self.work / "selection").read_text().strip(), selection)

    def test_coverage_requires_fresh_data(self):
        hook = self.work / ".ci/python-coverage.sh"
        hook.write_text('bash "$IFRL_CI_ROOT/ci/bazel-coverage.sh" //:unit\n')
        args = ("hook", ".ci/python-coverage.sh")
        self.invoke(*args, status=1)
        self.invoke(*args, LCOV="SF:app.py\n", status=1)
        lcov = "SF:app.py\nDA:1,1\nend_of_record\n"
        self.invoke(*args, LCOV=lcov)
        self.assertIn("--combined_report=lcov", self.last())
        self.assertEqual((self.work / "ci-reports/bazel-coverage/coverage.lcov").read_text(), lcov)
        self.invoke(*args, status=1)

    def test_aggregate_rejects_incomplete_jobs(self):
        source = (ROOT / ".github/workflows/python-baseline.yml").read_text()
        script = textwrap.dedent(source.split("      - name: Require complete results\n")[1]
                                 .split("        run: |\n")[1])
        for checks in ("success", "failure", "skipped", "cancelled"):
            for lint in ("success", "failure", "skipped", "cancelled"):
                output = self.work / "output"
                output.write_text("")
                process = subprocess.run(["bash", "-euo", "pipefail", "-c", script], check=False, capture_output=True, env={
                    "GITHUB_OUTPUT": str(output), "CHECKS": checks, "LINT": lint,
                    "EXPECTED_LINT": "success",
                })
                expected = checks == lint == "success"
                self.assertEqual(process.returncode == 0, expected)
                self.assertEqual(output.read_text(), "verified=true\n" if expected else "")

    def test_cachix_is_read_only(self):
        actions = ROOT / ".github"
        workflows = list((actions / "workflows").glob("*.yml"))
        self.assertTrue(workflows)
        for workflow in workflows:
            source = workflow.read_text()
            self.assertNotIn("CACHIX_AUTH_TOKEN", source)
            self.assertNotIn("cachix push", source)
            for call in source.split("uses: cachix/cachix-action@")[1:]:
                step = call.split("\n      - ", 1)[0]
                self.assertEqual([line.strip() for line in step.splitlines() if "skipPush:" in line], ["skipPush: true"])
                self.assertNotIn("authToken:", step)
        publish = (actions / "actions/fleet-cache-publish/action.yml").read_text()
        self.assertNotIn("cachix", publish.lower())
        self.assertIn("attic-token:", publish)
        self.assertIn('attic" push fleet:cache', publish)

    def test_oidc_and_expected_route(self):
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        publish, rest = workflow.split("\n  validate:\n")
        validate, gate = rest.split("\n  checks:\n")
        trusted = ("github.repository == 'heartpunk/ifrl' && github.event_name == 'push' && "
                   "github.ref == 'refs/heads/main' && vars.ATTIC_CI_ENABLED == 'true'")
        self.assertIn("\n  publish:\n    if: " + trusted + "\n", publish)
        self.assertEqual(workflow.count("id-token: write"), 1)
        self.assertIn("id-token: write", publish)
        self.assertIn("if: ${{ !(" + trusted + ") }}", validate)
        self.assertIn("steps: *check-steps", validate)
        self.assertIn("if: always()", gate)
        self.assertIn("EXPECTED: ${{ " + trusted + " && 'publish' || 'validate' }}", gate)
        script = textwrap.dedent(gate.split("        run: |\n")[1])
        for route, inactive in [("publish", "validate"), ("validate", "publish")]:
            success = {"result": "success", "outputs": {"verified": "true"}}
            skipped = {"result": "skipped"}
            for active, other, expected in [
                (success, skipped, True),
                (skipped, success, False),
                (skipped, skipped, False),
                (success, success, False),
                ({"result": "success"}, skipped, False),
                ({"result": "failure", "outputs": success["outputs"]}, skipped, False),
                ({"result": "cancelled"}, skipped, False),
            ]:
                result = subprocess.run(
                    ["bash", "-euo", "pipefail", "-c", script],
                    env={**self.env, "EXPECTED": route, "RESULTS": json.dumps({route: active, inactive: other})},
                    check=False, capture_output=True,
                )
                self.assertEqual(result.returncode == 0, expected, result.stderr)


if __name__ == "__main__":
    unittest.main()
