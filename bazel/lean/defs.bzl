"""Bazel actions for ordinary Lean module artifacts."""

load("@ifrl_lean_tools//:tools.bzl", "LEAN")

LeanModuleInfo = provider(fields = ["name", "olean", "server", "ir_sig", "ir"])

def _module(ctx):
    name = ctx.attr.module_name
    source = ctx.file.src
    module_source = name.replace(".", "/") + ".lean"
    if not source.path.endswith(module_source):
        fail("Source path does not match Lean module " + name)
    root = source.path[:-len(module_source)] or "."

    olean = ctx.actions.declare_file(ctx.label.name + ".olean")
    server = ctx.actions.declare_file(ctx.label.name + ".olean.server")
    private = ctx.actions.declare_file(ctx.label.name + ".olean.private")
    ir_sig = ctx.actions.declare_file(ctx.label.name + ".ir.sig")
    ir = ctx.actions.declare_file(ctx.label.name + ".ir")
    outputs = [olean, server, private, ir_sig, ir]

    imports = {}
    partitions = []
    for dep in ctx.attr.deps:
        info = dep[LeanModuleInfo]
        imports[info.name] = [[info.olean.path, info.server.path], [info.ir_sig.path, info.ir.path]]
        partitions.extend([info.olean, info.server, info.ir_sig, info.ir])

    external = ctx.files.artifacts
    roots = {}
    for artifact in external:
        prefix, relative = artifact.path.split("/lib/", 1)
        roots[prefix + "/lib/" + relative.split("/", 1)[0]] = True

    setup = ctx.actions.declare_file(ctx.label.name + ".setup.json")
    ctx.actions.write(setup, json.encode({
        "name": name,
        "package": ctx.attr.package_name,
        "isModule": True,
        "options": json.decode(ctx.attr.options),
        "plugins": [],
        "dynlibs": [],
        "importArts": imports,
    }))

    args = ctx.actions.args()
    args.add_all(ctx.attr.flags)
    args.add("--root", root)
    args.add("--setup", setup)
    args.add("-o", olean)
    args.add(source)
    portable = ctx.file.portable_lean
    ctx.actions.run(
        executable = portable if portable else LEAN,
        tools = depset(ctx.files.portable_runtime),
        arguments = [args],
        inputs = depset([source, setup] + partitions + external),
        outputs = outputs,
        env = {"LEAN_PATH": ":".join(sorted(roots))},
        mnemonic = "LeanModule",
        progress_message = "Compiling " + name,
        execution_requirements = {} if portable else {"no-remote": "1"},
    )
    return [
        DefaultInfo(files = depset(outputs)),
        LeanModuleInfo(name = name, olean = olean, server = server, ir_sig = ir_sig, ir = ir),
    ]

_module_rule = rule(
    implementation = _module,
    attrs = {
        "src": attr.label(mandatory = True, allow_single_file = [".lean"]),
        "module_name": attr.string(mandatory = True),
        "package_name": attr.string(mandatory = True),
        "options": attr.string(mandatory = True),
        "deps": attr.label_list(providers = [LeanModuleInfo]),
        "flags": attr.string_list(),
        "artifacts": attr.label(),
        "portable_lean": attr.label(allow_single_file = True, cfg = "exec"),
        "portable_runtime": attr.label(cfg = "exec"),
    },
)

def lean_module(name, options = {}, external = False, portable = False, **kwargs):
    """Build one module with the imports and compiler options resolved by Lake."""
    _module_rule(
        name = name,
        options = json.encode(options),
        artifacts = Label("@ifrl_lean_artifacts//:artifacts") if external else None,
        portable_lean = Label("@ifrl_lean_linux//:bin/lean") if portable else None,
        portable_runtime = Label("@ifrl_lean_linux//:runtime") if portable else None,
        **kwargs
    )

def _prebuilt_module(ctx):
    return [
        LeanModuleInfo(
            name = ctx.attr.module_name,
            olean = ctx.file.olean,
            server = ctx.file.server,
            ir_sig = ctx.file.ir_sig,
            ir = ctx.file.ir,
        ),
    ]

_prebuilt = rule(
    implementation = _prebuilt_module,
    attrs = {
        "module_name": attr.string(mandatory = True),
        "olean": attr.label(mandatory = True, allow_single_file = True),
        "server": attr.label(mandatory = True, allow_single_file = True),
        "ir_sig": attr.label(mandatory = True, allow_single_file = True),
        "ir": attr.label(mandatory = True, allow_single_file = True),
    },
)

def lean_prebuilt_modules(package_name, modules):
    """Expose the recorded partitions of already-built upstream modules."""
    for module in modules:
        stem = "@ifrl_lean_artifacts//:lib/" + package_name + "/" + module.replace(".", "/")
        _prebuilt(
            name = module,
            module_name = module,
            olean = Label(stem + ".olean"),
            server = Label(stem + ".olean.server"),
            ir_sig = Label(stem + ".ir.sig"),
            ir = Label(stem + ".ir"),
        )
