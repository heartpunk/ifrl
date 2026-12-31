"""Check expanded Bazel flags offline, or verify a cold remote action and cache hit."""

import argparse
import json
import os
import secrets
import shutil
import subprocess
import tempfile
from pathlib import Path

LAUNCHER = Path(__file__).resolve().parents[1] / "ci" / "bazel.sh"


def evidence(path, remote, chunking):
    options = {}
    runners = {}
    with path.open() as events:
        for event in map(json.loads, events):
            command = event.get("structuredCommandLine", {})
            if command.get("commandLineLabel") == "canonical":
                for section in command.get("sections", []):
                    for opt in section.get("optionList", {}).get("option", []):
                        options[opt["optionName"]] = opt.get("optionValue", "")
            summary = event.get("buildMetrics", {}).get("actionSummary", {})
            for runner in summary.get("runnerCount", []):
                runners[runner["name"]] = runner["count"]
    required = {
        "remote_cache_compression": True,
        "slim_profile": False,
        "experimental_profile_include_target_label": True,
        "experimental_profile_include_primary_output": True,
    }
    if chunking:
        required["experimental_remote_cache_chunking"] = True
    for flag, enabled in required.items():
        if options.get(flag) not in (("true", "1") if enabled else ("false", "0")):
            raise SystemExit(f"unexpected effective --{flag}, expected {enabled}")
    if not chunking and options.get("experimental_remote_cache_chunking") in ("true", "1"):
        raise SystemExit("chunking enabled without opt-in")
    logs = {
        "remote_grpc_log": "bazel-remote-grpc.log",
        "execution_log_compact_file": "execution_log.binpb.zst",
        "profile": "ifrl-profile.json.gz",
    }
    for flag, name in logs.items():
        destination = Path(options.get(flag, ""))
        if destination.name != name or not destination.parent.name.startswith("ifrl-bazel."):
            raise SystemExit(f"unexpected diagnostic path for --{flag}")
        if destination.exists():
            raise SystemExit(f"private diagnostic retained after exit for --{flag}")
    endpoint = "grpcs://remote.buildbuddy.io" if remote else ""
    if any(options.get(key, "") != endpoint for key in ("remote_executor", "remote_cache", "bes_backend")):
        raise SystemExit("effective backend did not match probe mode")
    return runners


def probe(work, remote):
    environment = os.environ.copy()
    environment["IFRL_BUILDBUDDY_MODE"] = "remote"
    environment["RUNNER_TEMP"] = str(work)
    chunking = environment.get("IFRL_BUILDBUDDY_CHUNKING") == "true"
    shell = "/bin/bash" if remote else (shutil.which("bash") or "/bin/bash")
    if not remote:
        # Exercise the real profile and command-line parser. Disable networking
        # to BuildBuddy at the last boundary, and never use real credentials.
        environment.pop("BUILDBUDDY_API_KEY", None)
        environment.pop("GITHUB_ACTIONS", None)
        rc = work / "empty.bazelrc"
        rc.touch(mode=0o600)
        environment["BUILDBUDDY_AUTH_RC"] = str(rc)
        environment["PROBE_BAZEL"] = shutil.which("bazel") or "/missing-bazel"
        wrapper = work / "bazel"
        wrapper.write_text(
            '#!/bin/sh\nexec "$PROBE_BAZEL" --nohome_rc "$@" '
            '--remote_executor= --remote_cache= --bes_backend= --spawn_strategy=local\n'
        )
        wrapper.chmod(0o700)
        environment["PATH"] = str(work) + os.pathsep + environment["PATH"]
    nonce = secrets.token_hex(16)
    (work / "MODULE.bazel").write_text('module(name = "ifrl_probe")\n')
    (work / "BUILD.bazel").write_text(
        f'genrule(name = "probe", outs = ["verdict"], cmd = "printf {nonce} >$@")\n'
    )
    for step in (["cold", "warm"] if remote else ["profile"]):
        events = work / f"{step}.json"
        subprocess.run([
            "bash", str(LAUNCHER), "--batch", f"--output_base={work / step}",
            "build", f"--shell_executable={shell}", "--disk_cache=",
            "--remote_accept_cached=" + ("true" if step == "warm" else "false"),
            f"--build_event_json_file={events}", "//:probe",
        ], env=environment, cwd=work, check=True)
        if (work / "bazel-bin/verdict").read_text() != nonce:
            raise SystemExit("wrong output from smoke action")
        runners = evidence(events, remote, chunking)
        print(json.dumps({"step": step, "chunking": chunking, "runners": runners}), flush=True)
        if step == "cold" and not runners.get("remote"):
            raise SystemExit("no uncached remote execution")
        if step == "warm" and (not runners.get("remote cache hit") or runners.get("remote")):
            raise SystemExit("no isolated remote cache reuse")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--remote", action="store_true", help="use an authorized BuildBuddy credential")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="ifrl-profile-") as directory:
        probe(Path(directory), args.remote)
