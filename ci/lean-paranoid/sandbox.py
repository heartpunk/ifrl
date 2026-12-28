#!/usr/bin/python3
"""Run one Lean action without network, runner credentials or writable job state."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

tool = Path(__file__)
workspace = tool.parent.parent
prefix, libraries = json.loads(tool.with_name("settings.json").read_text())
args = sys.argv[1:]
compiler = tool.name == "lean" and "-o" in args
search = []
mounts = [prefix, str(workspace), os.getcwd()]
if compiler or tool.name == "leanexport":
    mounts.extend(libraries)
    search.extend(filter(None, [os.getenv("LEAN_PATH"), *libraries]))
cmd = [
    "/usr/bin/bwrap",
    "--unshare-all",
    "--new-session",
    "--die-with-parent",
    "--ro-bind",
    "/usr",
    "/usr",
    "--ro-bind",
    "/etc",
    "/etc",
    "--symlink",
    "usr/bin",
    "/bin",
    "--symlink",
    "usr/lib",
    "/lib",
    "--symlink",
    "usr/lib64",
    "/lib64",
    "--proc",
    "/proc",
    "--dev",
    "/dev",
    "--tmpfs",
    "/tmp",
    "--clearenv",
    "--setenv",
    "LANG",
    "C.UTF-8",
    "--setenv",
    "PATH",
    prefix + "/bin:/usr/bin:/bin",
    "--setenv",
    "LEAN_NUM_THREADS",
    "2",
    "--setenv",
    "LEAN_ABORT_ON_PANIC",
    "1",
    "--setenv",
    "LEAN_PATH",
    ":".join(search),
    "--chdir",
    os.getcwd(),
]
for mount in mounts:
    cmd.extend(["--ro-bind", mount, mount])
with tempfile.TemporaryDirectory() as tmp:
    if compiler:
        pos = args.index("-o") + 1
        output = Path(args[pos])
        args[pos] = "/out/" + output.name
        cmd.extend(["--bind", tmp, "/out"])
    subprocess.run([*cmd, "--", prefix + "/bin/" + tool.name, *args], check=True)
    if compiler:
        for suffix in (".olean", ".olean.private", ".olean.server", ".ir", ".ir.sig"):
            dest = output.with_suffix(suffix)
            src = Path(tmp) / dest.name
            if src.is_file() and not src.is_symlink():
                shutil.copyfile(src, dest)
