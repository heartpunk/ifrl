"""Independent consumers of a single Lean 4.36 export."""

load("@ifrl_lean_tools//:tools.bzl", "LEAN")

_BIN = LEAN.rsplit("/", 1)[0]
_KERNELS = {
    "leanchecker": ["--silent", "--from-export"],
    "leanchecker-paranoid": ["--silent", "--from-export"],
    "lean4lean": ["--import"],
    "con-leche": [],
    "con-ron": [],
}

def _replay(ctx):
    export = ctx.file.export
    config = ctx.actions.declare_file(ctx.label.name + ".nanoda.json")
    ctx.actions.write(config, json.encode({
        "export_file_path": export.path,
        "use_stdin": False,
        "permitted_axioms": ["propext", "Classical.choice", "Quot.sound"],
        "unpermitted_axiom_hard_error": False,
        "num_threads": 4,
        "nat_extension": True,
        "string_extension": True,
    }))
    results = []
    for name in _KERNELS.keys() + ["nanoda", "axioms"]:
        inputs = [export]
        if name == "nanoda":
            inputs.append(config)
            argv = [_BIN + "/nanoda_bin", config.path]
        elif name == "axioms":
            inputs.append(ctx.file._audit)
            argv = [LEAN, "--run", ctx.file._audit.path, export.path]
        else:
            argv = [_BIN + "/" + name] + _KERNELS[name] + [export.path]
        result = ctx.actions.declare_file(ctx.label.name + "." + name + ".ok")
        ctx.actions.run_shell(
            inputs = inputs,
            outputs = [result],
            arguments = [result.path, name, export.path] + argv,
            command = """
set -eu
out=$1
name=$2
shift 2
test -s "$1"
shift
if [ "$name" = axioms ]; then
    "$@" > "$out"
    test -s "$out"
    exit 0
fi
"$@"
printf '%s\\n' "$name" > "$out"
""",
            env = {"LEAN_ABORT_ON_PANIC": "1", "LEAN_NUM_THREADS": "2", "PATH": _BIN + ":/bin:/usr/bin"},
            mnemonic = "LeanReplay",
            progress_message = "Checking " + export.basename + " with " + name,
        )
        results.append(result)
    if len(results) != 7:
        fail("Expected six kernel results and one axiom audit")
    return [DefaultInfo(files = depset(results))]

lean_paranoid = rule(
    implementation = _replay,
    attrs = {
        "export": attr.label(mandatory = True, allow_single_file = [".ndjson"]),
        "_audit": attr.label(default = Label("//bazel/lean:ParanoidAudit.lean"), allow_single_file = True),
    },
)
