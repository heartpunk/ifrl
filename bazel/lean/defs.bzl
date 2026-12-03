"""Compile ordinary Lake module facets and run Lean audits."""

load("@ifrl_lean_tools//:tools.bzl", "LEAN", "PYTHON")

LeanModuleInfo = provider(fields = ["name", "products"])

_PARTITIONS = [".olean", ".olean.server", ".olean.private", ".ir.sig", ".ir"]

def _run(ctx, module, outputs):
    args = ctx.actions.args()
    args.use_param_file("@%s", use_always = True)
    args.set_param_file_format("multiline")
    args.add(LEAN)
    args.add(ctx.file.src)
    args.add(module)
    args.add(ctx.attr.setup)
    args.add(outputs[0])
    args.add(ctx.file.roots.path if ctx.file.roots else "")
    args.add_all(ctx.attr.flags, before_each = "--flag")

    partitions = []
    for dep in ctx.attr.deps:
        info = dep[LeanModuleInfo]
        args.add("--dep")
        args.add(info.name)
        args.add_all(info.products)
        partitions.extend(info.products if not module else [info.products[index] for index in [0, 1, 3, 4]])

    ctx.actions.run(
        executable = PYTHON,
        arguments = [ctx.file._compiler.path, args],
        inputs = depset(
            direct = [ctx.file.src, ctx.file._compiler] + partitions + ([ctx.file.roots] if ctx.file.roots else []),
            transitive = [ctx.attr.artifacts[DefaultInfo].files] if ctx.attr.artifacts else [],
        ),
        outputs = outputs,
        mnemonic = "LeanModule" if module else "LeanAudit",
        progress_message = "Compiling " + module if module else "Checking " + str(ctx.label),
        execution_requirements = {"no-remote": "1"},
    )

def _module(ctx):
    products = [ctx.actions.declare_file(ctx.label.name + suffix) for suffix in _PARTITIONS]
    _run(ctx, ctx.attr.module_name, products)
    return [
        DefaultInfo(files = depset(products)),
        LeanModuleInfo(name = ctx.attr.module_name, products = products),
    ]

def _audit(ctx):
    output = ctx.actions.declare_file(ctx.label.name + ".stdout")
    _run(ctx, "", [output])
    return [DefaultInfo(files = depset([output]))]

_attrs = {
    "src": attr.label(mandatory = True, allow_single_file = [".lean"]),
    "deps": attr.label_list(providers = [LeanModuleInfo]),
    "flags": attr.string_list(),
    "setup": attr.string(),
    "roots": attr.label(allow_single_file = True),
    "artifacts": attr.label(),
    "_compiler": attr.label(default = "//bazel/lean:compile.py", allow_single_file = True),
}

_module_rule = rule(
    implementation = _module,
    attrs = dict(_attrs, module_name = attr.string(mandatory = True)),
)

_audit_rule = rule(implementation = _audit, attrs = _attrs)

def _external(enabled):
    if not enabled:
        return {}
    return {
        "artifacts": Label("@ifrl_lean_artifacts//:artifacts"),
        "roots": Label("@ifrl_lean_artifacts//:roots"),
    }

def lean_module(name, module_name, package_name, options = {}, external = False, **kwargs):
    """Build the five imported partitions of a Lean module."""
    setup = {
        "name": module_name,
        "package": package_name,
        "isModule": True,
        "options": options,
        "plugins": [],
        "dynlibs": [],
    }
    _module_rule(
        name = name,
        module_name = module_name,
        setup = json.encode(setup),
        **dict(kwargs, **_external(external))
    )

def lean_audit(name, external = False, **kwargs):
    """Run Lean with the supplied modules on its search path and save stdout."""
    _audit_rule(name = name, **dict(kwargs, **_external(external)))
