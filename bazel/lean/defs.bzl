"""Bazel actions for ordinary Lean module artifacts."""

load("@ifrl_lean_tools//:tools.bzl", "LEAN", _prebuilt_mathlib = "FLOATLIB_PREBUILT_MATHLIB")
load(":native.bzl", "lean_native_object")

FLOATLIB_PREBUILT_MATHLIB = _prebuilt_mathlib

LeanModuleInfo = provider(fields = ["name", "olean", "server", "ir_sig", "ir"])

_LeanImportClosure = provider(fields = ["entries"])

def _import_closure(target, ctx):
    dependencies = getattr(ctx.rule.attr, "deps", []) + getattr(ctx.rule.attr, "transitive_deps", [])
    entries = []
    if LeanModuleInfo in target:
        info = target[LeanModuleInfo]
        private = None
        for file in target[DefaultInfo].files.to_list():
            if file.path == info.olean.path + ".private":
                private = file
        source = getattr(ctx.rule.file, "src", None)
        entries.append((info.name, info.olean, info.server, private, info.ir_sig, info.ir, source != None))
    return [_LeanImportClosure(entries = depset(
        entries,
        transitive = [dep[_LeanImportClosure].entries for dep in dependencies if _LeanImportClosure in dep],
    ))]

_transitive_imports = aspect(
    implementation = _import_closure,
    attr_aspects = ["deps", "transitive_deps"],
)

def _closed_imports(dependencies):
    chosen = {}
    for dep in dependencies:
        for entry in dep[_LeanImportClosure].entries.to_list():
            name = entry[0]
            previous = chosen.get(name)
            if previous == None or (entry[-1] and not previous[-1]):
                chosen[name] = entry
            elif previous[-1] == entry[-1] and previous != entry:
                fail("Multiple Lean modules in dependency closure supply " + name)
    return chosen

def _module(ctx):
    name = ctx.attr.module_name
    source = ctx.file.src
    module_source = name.replace(".", "/") + ".lean"
    if not source.path.endswith(module_source):
        fail("Source path does not match Lean module " + name)
    root = source.path[:-len(module_source)] or "."

    olean = ctx.actions.declare_file(ctx.label.name + ".olean")
    server, private, ir_sig, ir = (None, None, None, None)
    if not ctx.attr.legacy:
        server = ctx.actions.declare_file(ctx.label.name + ".olean.server")
        private = ctx.actions.declare_file(ctx.label.name + ".olean.private")
        ir_sig = ctx.actions.declare_file(ctx.label.name + ".ir.sig")
        ir = ctx.actions.declare_file(ctx.label.name + ".ir")
    outputs = [file for file in [olean, server, private, ir_sig, ir] if file != None]

    imports = {}
    partitions = []
    for dep in ctx.attr.deps:
        info = dep[LeanModuleInfo]
        imports[info.name] = [[info.olean.path, info.server.path], [info.ir_sig.path, info.ir.path]]
        partitions.extend([info.olean, info.server, info.ir_sig, info.ir])

    for import_name, entry in _closed_imports(ctx.attr.transitive_deps).items():
        _, imported_olean, imported_server, imported_private, imported_sig, imported_ir, _ = entry
        oleans = [imported_olean]
        if imported_server != None:
            oleans.append(imported_server)
        if (ctx.attr.legacy or import_name in ctx.attr.private_imports) and imported_private != None:
            oleans.append(imported_private)
        ir_files = [imported_sig, imported_ir] if imported_ir != None else []
        artifact_groups = [oleans, ir_files] if ir_files else [oleans]
        imports[import_name] = [[file.path for file in group] for group in artifact_groups]
        partitions.extend(oleans + ir_files)

    external = ctx.files.artifacts
    roots = {}
    for artifact in external:
        prefix, relative = artifact.path.split("/lib/", 1)
        roots[prefix + "/lib/" + relative.split("/", 1)[0]] = True

    setup = ctx.actions.declare_file(ctx.label.name + ".setup.json")
    ctx.actions.write(setup, json.encode({
        "name": name,
        "package": ctx.attr.package_name,
        "isModule": not ctx.attr.legacy,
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
    native_outputs = []
    native_providers = []
    if ctx.attr.emit_c:
        if not ctx.attr.legacy:
            fail("Native compilation currently requires legacy Lean modules")
        c = ctx.actions.declare_file(ctx.label.name + ".c")
        args.add("-c", c)
        native_outputs.append(c)
        native_providers.append(lean_native_object(ctx, c))
    args.add(source)
    ctx.actions.run(
        executable = LEAN,
        arguments = [args],
        inputs = depset([source, setup] + partitions + external),
        outputs = outputs + native_outputs,
        env = {"LEAN_PATH": ":".join(sorted(roots))},
        mnemonic = "LeanModule",
        progress_message = "Compiling " + name,
        execution_requirements = {} if ctx.attr.worker else {"no-remote": "1"},
    )
    return [
        DefaultInfo(files = depset(outputs)),
        LeanModuleInfo(name = name, olean = olean, server = server, ir_sig = ir_sig, ir = ir),
    ] + native_providers

_module_rule = rule(
    implementation = _module,
    attrs = {
        "src": attr.label(mandatory = True, allow_single_file = [".lean"]),
        "module_name": attr.string(mandatory = True),
        "package_name": attr.string(mandatory = True),
        "options": attr.string(mandatory = True),
        "deps": attr.label_list(providers = [LeanModuleInfo]),
        "transitive_deps": attr.label_list(aspects = [_transitive_imports], providers = [LeanModuleInfo]),
        "legacy": attr.bool(),
        "emit_c": attr.bool(),
        "private_imports": attr.string_list(),
        "flags": attr.string_list(),
        "artifacts": attr.label(),
        "worker": attr.bool(),
    },
)

def lean_module(name, options = {}, external = False, worker = False, deps = [], transitive_imports = False, **kwargs):
    """Build one module with its declared imports and compiler options."""
    _module_rule(
        name = name,
        options = json.encode(options),
        artifacts = Label("@ifrl_lean_artifacts//:artifacts") if external else None,
        worker = worker,
        deps = [] if transitive_imports else deps,
        transitive_deps = deps if transitive_imports else [],
        **kwargs
    )

def _prebuilt_module(ctx):
    return [
        DefaultInfo(files = depset([ctx.file.olean, ctx.file.server, ctx.file.private, ctx.file.ir_sig, ctx.file.ir])),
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
        "private": attr.label(mandatory = True, allow_single_file = True),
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
            private = Label(stem + ".olean.private"),
            ir_sig = Label(stem + ".ir.sig"),
            ir = Label(stem + ".ir"),
        )
