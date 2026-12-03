"""Source-derived import closures for Mathlib modules outside the recording."""

load("//:imports.bzl", "MATHLIB_IMPORTS")

def _source_import_closure(modules):
    # Lean's importArts needs the transitive partitions as well as the direct imports.
    deps = {}
    for module in modules:
        deps.update({dep: None for dep in MATHLIB_IMPORTS[module]})
        components = module.split(".")
        deps["//{}:{}".format("/".join(components[:-1]), components[-1])] = None
    return deps.keys()

HAND_MODELED_IMPORTS = {
    "Mathlib.Data.Int.NatAbs": _source_import_closure([
        "Mathlib.Algebra.GroupWithZero.Hom",
        "Mathlib.Algebra.GroupWithZero.Nat",
        "Mathlib.Algebra.Ring.Int.Defs",
    ]),
    "Mathlib.Tactic.Positivity.Finset": _source_import_closure([
        "Mathlib.Algebra.Order.BigOperators.Group.Finset",
        "Mathlib.Data.Finset.Density",
        "Mathlib.Tactic.NormNum.Basic",
    ]),
}
