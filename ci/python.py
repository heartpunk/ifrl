"""Run existing Python checks, branch coverage, and bounded daily mutation testing."""

import argparse
import hashlib
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from collections import Counter
from datetime import UTC, datetime
from pathlib import Path


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n")


def run(command, log, timeout=600, cwd=None):
    """Bound the command and its process group, retaining output even on failure."""
    with log.open("w") as output:
        print(shlex.join(command), flush=True)
        process = subprocess.Popen(
            command, cwd=cwd, stdout=output, stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        try:
            return process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGTERM)
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
            return 124


def files_for(paths):
    tracked = subprocess.check_output(["git", "ls-files", "-z"], text=True).split("\0")
    return sorted(
        path for path in tracked if path.endswith(".py")
        and any(path == prefix or path.startswith(prefix.rstrip("/") + "/") for prefix in paths)
        and not Path(path).name.startswith("test_") and not path.endswith("_test.py")
    )


def lint_files(paths, base_sha):
    """Select tracked Python paths without splitting Git's quoted filenames."""
    event = os.getenv("GITHUB_EVENT_NAME")
    if (event == "workflow_dispatch" and not base_sha) or (
        event == "push" and base_sha == "0" * 40
    ):
        command = ["git", "ls-files", "-z", "--", *paths]
    else:
        if not re.fullmatch(r"[0-9a-f]{40}", base_sha) or base_sha == "0" * 40:
            raise ValueError("lint requires a valid event base SHA")
        head_sha = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
        if base_sha == head_sha:
            raise ValueError("IFRL_LINT_BASE_SHA must differ from HEAD")
        subprocess.run(
            ["git", "fetch", "--no-tags", "--depth=1", "origin", base_sha],
            check=True,
        )
        command = [
            "git", "diff", "--name-only", "-z", "--diff-filter=ACMR",
            base_sha, "HEAD", "--", *paths,
        ]
    entries = subprocess.check_output(command).split(b"\0")
    return sorted(os.fsdecode(path) for path in entries if path.endswith(b".py"))


def configure_mutation_engine():
    """Work around Cosmic Ray 8.7's qualified exception tuple mutation bug."""
    from cosmic_ray.exceptions import CosmicRayTestingException
    from cosmic_ray.operators.exception_replacer import ExceptionReplacer
    from parso.python.tree import Name

    original = ExceptionReplacer.mutate

    def replace_exception(self, node, index):
        target = self._name_nodes(node)[index]
        if isinstance(target, Name):
            return original(self, node, index)
        # Qualified exceptions are syntax subtrees, without a writable value.
        replacement = Name(
            CosmicRayTestingException.__name__, target.start_pos,
            prefix=target.get_first_leaf().prefix,
        )
        parent = target.parent
        parent.children[parent.children.index(target)] = replacement
        replacement.parent = parent
        return node

    ExceptionReplacer.mutate = replace_exception


def coverage(config, report):
    from coverage import Coverage

    sources = files_for(config["sources"])
    if not sources:
        raise ValueError("Python sources were configured but no tracked files matched")
    rcfile = report / "coverage.ini"
    rcfile.write_text(
        "[run]\nbranch = true\nparallel = true\npatch = subprocess\n"
        "concurrency = multiprocessing\nsigterm = true\n"
        f"data_file = {report / 'coverage-data'}\nsource =\n    "
        + "\n    ".join(sorted({str(Path(path).parent.resolve()) for path in sources}))
        + "\n[report]\ninclude =\n    "
        + "\n    ".join(str(Path(path).resolve()) for path in sources)
        + "\nshow_missing = true\n"
    )
    codes = []
    for index, command in enumerate(config["tests"]):
        codes.append(run(
            [sys.executable, "-m", "coverage", "run", f"--rcfile={rcfile}", *command],
            report / f"tests-{index}.log", config.get("test_timeout", 600),
        ))
    cov = Coverage(config_file=str(rcfile))
    cov.combine()
    cov.save()
    cov.xml_report(outfile=str(report / "coverage.xml"))
    cov.json_report(outfile=str(report / "coverage.json"))
    cov.html_report(directory=str(report / "html"))
    with (report / "coverage.txt").open("w") as output:
        cov.report(file=output)
    write_json(report / "status.json", {"test_exit_codes": codes, "sources": sources})
    print((report / "coverage.txt").read_text())
    return int(any(codes))


def mutation(config, report):
    from contextlib import chdir

    from attrs import evolve
    from cosmic_ray.mutating import mutate_and_test
    from cosmic_ray.work_db import WorkDB, use_db
    from cosmic_ray.work_item import TestOutcome

    configure_mutation_engine()
    sources = files_for(config.get("mutation_sources", config["sources"]))
    if not sources:
        write_json(report / "status.json", {
            "status": "not-applicable",
            "reason": config["mutation_not_applicable"],
        })
        return 0
    day = datetime.now(UTC).date()
    cache = Path("ci-mutation-cache").resolve()
    cache.mkdir(exist_ok=True)
    mutant_timeout = config.get("mutation_timeout", 60)
    baseline_timeout = config.get("mutation_baseline_timeout", 60)
    # Reserve 45 minutes inside GitHub's six-hour job ceiling for setup,
    # the cold baseline, and report/cache upload.
    budget = 18_900
    status = {
        "status": "incomplete", "date": str(day), "sources": sources,
        "execution_budget_seconds": budget, "per_mutant_seconds": mutant_timeout,
        "baseline_budget_seconds": baseline_timeout, "initialization_budget_seconds": 300,
    }
    write_json(report / "status.json", status)
    with tempfile.TemporaryDirectory(prefix="ifrl-mutation-") as temporary:
        work = Path(temporary)
        # Mutations never touch the checked-out sources or tests.
        tracked = subprocess.check_output(["git", "ls-files", "-z"], text=True).split("\0")
        for name in filter(None, tracked):
            if "__pycache__" in Path(name).parts or name.endswith(".pyc"):
                continue
            target = work / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(name, target)
        os.environ["PYTHONDONTWRITEBYTECODE"] = "1"
        commands = config.get("mutation_command") or " && ".join(
            shlex.join([sys.executable, *c]) for c in config["tests"]
        )
        test_command = shlex.join(["bash", "-c", "{ " + commands + "; } 2>&1"])
        cfg = report / "cosmic-ray.toml"
        cfg.write_text(
            f"[cosmic-ray]\nmodule-path = {json.dumps(sources)}\n"
            f"timeout = {float(mutant_timeout)}\nexcluded-modules = []\n"
            f"test-command = {json.dumps(test_command)}\n"
            '[cosmic-ray.distributor]\nname = "local"\n'
        )
        os.environ["IFRL_MUTATION_PHASE"] = "baseline"
        baseline = run(["bash", "-c", commands], report / "baseline.log", baseline_timeout, work)
        os.environ["IFRL_MUTATION_PHASE"] = "mutation"
        status["baseline_exit_code"] = baseline
        if baseline:
            status["status"] = "incomplete" if baseline in (124, 125) else "baseline-failed"
            write_json(report / "status.json", status)
            return 1
        sample_db = cache / "session.sqlite"
        if sample_db.exists():
            with use_db(sample_db, WorkDB.Mode.open) as previous:
                finished = next(iter(previous.pending_work_items), None) is None
            if finished:
                # A completed campaign is rerun on the next daily invocation.
                # Only unfinished campaigns resume their saved pending work.
                shutil.copy2(sample_db, report / "previous-campaign.sqlite")
                sample_db.unlink()
        if not sample_db.exists():
            init = run(["cosmic-ray", "init", str(cfg), str(sample_db)],
                       report / "init.log", 300, work)
            status["init_exit_code"] = init
            if init:
                if sample_db.exists():
                    shutil.copy2(sample_db, report / "incomplete-init.sqlite")
                    sample_db.unlink()
                write_json(report / "status.json", status)
                return 1
        code = 0
        started = time.monotonic()
        with (
            use_db(sample_db, WorkDB.Mode.open) as database,
            chdir(work),
            (report / "execution.log").open("w") as log,
        ):
            for item in database.pending_work_items:
                if time.monotonic() - started > budget - mutant_timeout:
                    code = 124
                    break
                result = mutate_and_test(item.mutations, test_command, mutant_timeout)
                if "IFRL_MUTATION_INFRASTRUCTURE" in (result.output or ""):
                    result = evolve(result, test_outcome=TestOutcome.INCOMPETENT)
                database.set_result(item.job_id, result)
                print(item.job_id, result.worker_outcome, result.test_outcome,
                      file=log, flush=True)
        status["execution_exit_code"] = code
        with use_db(sample_db, WorkDB.Mode.open) as sample:
            results = list(sample.results)
            status["available_mutants"] = sample.num_work_items
            status["completed_mutants"] = len(results)
            status["outcomes"] = dict(Counter(
                "timeout" if result.output == "timeout"
                or "IFRL_MUTATION_TIMEOUT" in (result.output or "") else
                (result.test_outcome.value if result.test_outcome else result.worker_outcome.value)
                for _, result in results
            ))
            errors = any(
                result.worker_outcome.value != "normal"
                or (result.test_outcome is not None and result.test_outcome.value == "incompetent")
                for _, result in results
            )
        status["status"] = (
            "complete" if code == 0 and not errors
            and len(results) == status["available_mutants"] else "incomplete"
        )
        shutil.copy2(sample_db, report / "session.sqlite")
        write_json(report / "status.json", status)
        for command, filename in (
            (["cosmic-ray", "dump", str(sample_db)], "mutations.jsonl"),
            (["cr-report", str(sample_db), "--show-output", "--show-diff",
              "--show-pending"], "cosmic-ray-raw.txt"),
            (["cr-html", str(sample_db)], "cosmic-ray-raw.html"),
        ):
            if run(command, report / filename, 60, work):
                status["status"] = "report-failed"
        write_json(report / "status.json", status)
        (report / "summary.txt").write_text(
            f"Campaign: {status['status']}\n"
            f"Completed: {status['completed_mutants']} / {status['available_mutants']}\n"
            + "\n".join(f"{name}: {count}" for name, count in status["outcomes"].items())
            + "\n\nTimeouts and engine errors are separate from confirmed kills.\n"
            "Cosmic Ray's raw text/HTML summaries count all non-survivors as killed;\n"
            "use the corrected counts above and status.json to assess this campaign.\n"
        )
    print(json.dumps(status, indent=2))
    # Surviving mutants and individual mutation timeouts are reported as gaps.
    # Budget exhaustion is an explicit partial result, not a completed campaign.
    # Engine errors and failed baselines still fail the job.
    return int(errors or code not in (0, 124) or status["status"] == "report-failed")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["lint", "coverage", "mutation"])
    args = parser.parse_args()
    config_path = Path(".ci/python.json")
    config = json.loads(config_path.read_text())
    report = Path("ci-reports") / args.mode
    report.mkdir(parents=True, exist_ok=True)
    report = report.resolve()
    write_json(report / "provenance.json", {
        "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
        "config_sha256": hashlib.sha256(config_path.read_bytes()).hexdigest(),
        "config": config, "python": sys.version,
        "run_url": f"{os.getenv('GITHUB_SERVER_URL', '')}/{os.getenv('GITHUB_REPOSITORY', '')}"
                   f"/actions/runs/{os.getenv('GITHUB_RUN_ID', '')}",
    })
    os.environ["PYTHONPATH"] = os.pathsep.join(
        part for part in config.get("pythonpath", ["."])
        + os.getenv("PYTHONPATH", "").split(os.pathsep) if part
    )
    if not config["sources"]:
        write_json(report / "status.json", {
            "status": "not-applicable", "reason": config["not_applicable"],
        })
        return 0
    if args.mode == "lint":
        base_sha = os.getenv("IFRL_LINT_BASE_SHA", "").strip()
        changed = lint_files(config.get("lint_sources", config["sources"]), base_sha)
        if not changed:
            (report / "ruff.txt").write_text("No changed Python source files.\n")
            write_json(report / "status.json", {
                "base_sha": base_sha, "changed_python_files": [],
            })
            print("No changed Python source files.")
            return 0
        command = ["ruff", "check", "--isolated", "--", *changed]
        code = run(command, report / "ruff.txt")
        write_json(report / "status.json", {
            "base_sha": base_sha, "changed_python_files": changed,
            "exit_code": code,
        })
        print((report / "ruff.txt").read_text())
        return code
    if args.mode == "coverage":
        return coverage(config, report)
    return mutation(config, report)


if __name__ == "__main__":
    raise SystemExit(main())
