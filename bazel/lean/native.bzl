"""Link a self-contained Lean executable from the ordinary module graph.

The pinned leanc supplies the Lean runtime and standard library. Every other
module in the import closure must supply its own object, even when only a
transitive import needs it. A prebuilt olean cannot serve as a native archive.
"""

load("@ifrl_lean_tools//:tools.bzl", "LEAN")

_LEANC = LEAN.rsplit("/", 1)[0] + "/leanc"
_LeanNativeInfo = provider(fields = ["objects"])

def _compile_resources(_os, _input_size):
    return {"cpu": 1, "memory": 768}

def _link_resources(_os, _input_size):
    return {"cpu": 1, "memory": 1536}

def lean_native_object(ctx, c):
    """Register one native object without rebuilding the module or its imports."""
    transitive = []
    for dep in ctx.attr.deps + ctx.attr.transitive_deps:
        if _LeanNativeInfo not in dep:
            fail("{} needs native code from {} (missing emit_c)".format(ctx.label, dep.label))
        transitive.append(dep[_LeanNativeInfo].objects)
    obj = ctx.actions.declare_file(ctx.label.name + ".o")
    ctx.actions.run(
        executable = _LEANC,
        arguments = ["-O3", "-DNDEBUG", "-c", c.path, "-o", obj.path],
        inputs = [c],
        outputs = [obj],
        mnemonic = "LeanNativeCompile",
        resource_set = _compile_resources,
        execution_requirements = {} if ctx.attr.worker else {"no-remote": "1"},
    )
    return _LeanNativeInfo(objects = depset([obj], transitive = transitive))

def _link(ctx):
    objects = ctx.attr.root[_LeanNativeInfo].objects
    output = ctx.actions.declare_file(ctx.label.name)
    args = ctx.actions.args()
    args.add("-o", output)
    args.add_all(objects)
    ctx.actions.run(
        executable = _LEANC,
        arguments = [args],
        inputs = objects,
        outputs = [output],
        mnemonic = "LeanNativeLink",
        resource_set = _link_resources,
        execution_requirements = {} if ctx.attr.worker else {"no-remote": "1"},
    )
    return [DefaultInfo(executable = output)]

_attrs = {
    "root": attr.label(mandatory = True, providers = [_LeanNativeInfo]),
    "worker": attr.bool(),
}

lean_binary = rule(implementation = _link, attrs = _attrs, executable = True)
lean_binary_test = rule(implementation = _link, attrs = _attrs, test = True)
