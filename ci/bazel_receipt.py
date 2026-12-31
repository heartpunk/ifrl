"""Check private Bazel event streams before accepting a project hook."""

import json
import sys
from pathlib import Path


def check(directory, hook):
    coverage = hook == ".ci/python-coverage.sh"
    allowed = {"test", "coverage"} if coverage else {"build", "test"}
    receipts = list(directory.iterdir())
    if not receipts:
        raise ValueError("hook did not invoke the shared Bazel launcher")
    if coverage and not any(path.name.startswith("coverage.") for path in receipts):
        raise ValueError("Python hook did not run Bazel coverage")

    for path in receipts:
        command = path.name.partition(".")[0]
        if command not in allowed or path.suffix != ".done":
            raise ValueError("unexpected or incomplete Bazel invocation")
        completed = finished = False
        with path.open() as records:
            for line in records:
                event = json.loads(line)
                identity = event.get("id", {})
                if (command == "build" and identity.get("targetCompleted", {}).get("label")
                        and event.get("completed", {}).get("success") is True):
                    completed = True
                if command != "build" and identity.get("testSummary", {}).get("label"):
                    # Cached tests have a real passing summary even when the
                    # current invocation ran no test processes.
                    if event.get("testSummary", {}).get("overallStatus") != "PASSED":
                        raise ValueError("test summary was absent or unsuccessful")
                    completed = True
                if "finished" in event:
                    status = event["finished"].get("exitCode", {})
                    finished = status.get("name") == "SUCCESS" and not status.get("code")
        if not completed or not finished:
            raise ValueError("expected a nonempty, successful Bazel target or test set")


if __name__ == "__main__":
    try:
        check(Path(sys.argv[1]), sys.argv[2])
    except (OSError, json.JSONDecodeError) as error:
        raise SystemExit("invalid or unavailable Bazel event stream") from error
    except ValueError as error:
        raise SystemExit(str(error)) from error
