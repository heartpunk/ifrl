"""Require each requested target to finish in the private Bazel event stream."""

import json
import sys
from pathlib import Path


def matches(pattern, label):
    """Match ordinary workspace target patterns against Bazel's expansion."""
    if pattern.startswith(":"):
        pattern = "//" + pattern
    package, _, name = pattern.partition(":")
    actual, _, _ = label.partition(":")
    if package.endswith("/..."):
        parent = package.removesuffix("...")
        return actual == parent.rstrip("/") or actual.startswith(parent)
    if name in ("all", "all-targets", "*"):
        return actual == package
    return label == (pattern if name else f"{package}:{package.rsplit('/', 1)[-1]}")


def configuration(target):
    return target["label"], target.get("configuration", {}).get("id")


def execution_counts(metrics):
    """Report only totals from one complete Bazel runner histogram."""
    unavailable = "actions=unavailable remote_actions=unavailable remote_cache_hits=unavailable"
    if len(metrics) != 1 or not isinstance(metrics[0], dict):
        return unavailable
    summary = metrics[0].get("actionSummary")
    if not isinstance(summary, dict) or not isinstance(summary.get("runnerCount"), list):
        return unavailable
    counts = {}
    for item in summary["runnerCount"]:
        if not isinstance(item, dict):
            return unavailable
        name, count = item.get("name"), item.get("count")
        if not isinstance(name, str) or not name or name in counts or type(count) is not int or count < 0:
            return unavailable
        counts[name] = count
    # Bazel SpawnStats counts actions in total, but each action can spawn
    # several processes. Its local action-cache hits are outside that total.
    total = counts.pop("total", None)
    counts.pop("action cache hit", None)
    if total is None or sum(counts.values()) < total:
        return unavailable
    return (f"actions={total} remote_actions={counts.get('remote', 0)} "
            f"remote_cache_hits={counts.get('remote cache hit', 0)}")


def verify(path, command, requested):
    # Pattern expansion is the authority for wildcard and test-suite labels.
    # Join configured target IDs to completion and test events, including
    # split configurations. A success for a different target cannot count.
    patterns, expanded, suites = set(), set(), {}
    configured, tests, completed, passed = {}, set(), set(), set()
    metrics = []
    finished = False
    with path.open() as records:
        for line in records:
            event = json.loads(line)
            if "buildMetrics" in event:
                metrics.append(event["buildMetrics"])
            identity = event.get("id", {})
            children = event.get("children", [])
            if "pattern" in identity:
                patterns.update(identity["pattern"]["pattern"])
                expanded.update(c["targetConfigured"]["label"] for c in children if "targetConfigured" in c)
                for suite in event.get("expanded", {}).get("testSuiteExpansions", []):
                    suites[suite["suiteLabel"]] = set(suite.get("testLabels", []))
            if "targetConfigured" in identity and not identity["targetConfigured"].get("aspect"):
                label = identity["targetConfigured"]["label"]
                targets = {configuration(c["targetCompleted"]) for c in children if "targetCompleted" in c}
                configured[label] = targets
                details = event.get("configured", {})
                if details.get("testSize") or details.get("targetKind", "").endswith("_test rule"):
                    tests.update(targets)
            if "targetCompleted" in identity and event.get("completed", {}).get("success") is True:
                completed.add(configuration(identity["targetCompleted"]))
                tests.update(configuration(c["testSummary"]) for c in children if "testSummary" in c)
            if "testSummary" in identity and event.get("testSummary", {}).get("overallStatus") == "PASSED":
                # A cached test still produces a real passing summary.
                passed.add(configuration(identity["testSummary"]))
            if "finished" in event:
                status = event["finished"].get("exitCode", {})
                finished = status.get("name") == "SUCCESS" and not status.get("code")

    if not finished or not expanded or not requested.issubset(patterns):
        raise ValueError("missing requested targets or successful Bazel completion")
    for pattern in patterns:
        if not pattern.startswith(("//", ":")):
            continue
        if pattern in suites:
            members = suites[pattern]
            if not members or not members.issubset(expanded):
                raise ValueError("test suite expansion is empty or incomplete")
        elif not any(matches(pattern, label) for label in expanded):
            raise ValueError("a requested Bazel pattern selected no targets")
    for label in expanded:
        targets = configured.get(label)
        if not targets or not targets.issubset(completed):
            raise ValueError("an expanded Bazel target did not finish")
    if command != "build" and (not tests or not tests.issubset(passed)):
        raise ValueError("a selected test has no passing summary")
    return (f"ifrl-bazel: verified command={command} targets={len(expanded)} tests={len(passed)} "
            f"{execution_counts(metrics)}")


def check(directory, hook):
    coverage = hook == ".ci/python-coverage.sh"
    allowed = {"test", "coverage"} if coverage else {"build", "test"}
    receipts = [path for path in directory.iterdir() if path.suffix != ".requested"]
    if not receipts:
        raise ValueError("hook did not invoke the shared Bazel launcher")
    if coverage and not any(path.name.startswith("coverage.") for path in receipts):
        raise ValueError("Python hook did not run Bazel coverage")
    summaries = []
    for path in receipts:
        command = path.name.partition(".")[0]
        if command not in allowed or path.suffix != ".done":
            raise ValueError("unexpected or incomplete Bazel invocation")
        requested = path.with_suffix(".requested").read_text().split("\0")
        summaries.append(verify(path, command, set(filter(None, requested))))
    for summary in summaries:
        print(summary, file=sys.stderr)


if __name__ == "__main__":
    try:
        check(Path(sys.argv[1]), sys.argv[2])
    except (OSError, KeyError, json.JSONDecodeError) as error:
        raise SystemExit("invalid or unavailable Bazel event stream") from error
    except ValueError as error:
        raise SystemExit(str(error)) from error
