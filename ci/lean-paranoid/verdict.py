"""Produce a canonical receipt only for complete, successful replays."""

import json
import os
import sys
from pathlib import Path

KERNELS = {
    "leanchecker": "Lean default",
    "leanchecker-paranoid": "Lean paranoid",
    "lean4lean": "lean4lean",
    "nanoda": "nanoda",
    "con-leche": "con-leche",
    "con-ron": "con-ron",
}
LEGAL = {"propext", "Quot.sound", "Classical.choice"}


def validate(receipt):
    if not isinstance(receipt, dict) or set(receipt) != {
        "kernels",
        "axioms",
        "sha",
        "target",
    }:
        raise ValueError("incomplete receipt")
    if (
        receipt["sha"] != os.environ["GITHUB_SHA"]
        or receipt["target"] != os.environ["TARGET"]
    ):
        raise ValueError("different input")
    if receipt["kernels"] != dict.fromkeys(KERNELS, "accept"):
        raise ValueError("missing or failed kernel")
    axes = receipt["axioms"]
    if (
        not isinstance(axes, list)
        or axes != sorted(set(axes))
        or not set(axes) <= LEGAL
    ):
        raise ValueError("invalid footprint")
    return receipt


def read(path, mode):
    if mode == "lake":
        lines = path.read_text().splitlines()
        actual = [s for s in lines if s.endswith(" kernel accepts the solution")]
        expected = [k + " kernel accepts the solution" for k in KERNELS.values()]
        if sorted(actual) != sorted(expected):
            raise ValueError(f"unexpected Lake verdicts {actual}")
        [audit] = [
            s for s in lines if s == "Uses no axioms" or s.startswith("Uses axioms: ")
        ]
        axes = (
            []
            if audit == "Uses no axioms"
            else audit.removeprefix("Uses axioms: ").split(", ")
        )
    elif mode == "bazel":
        for k in KERNELS:
            if (path / f"replay.{k}.ok").read_text() != k + "\n":
                raise ValueError("invalid verdict for " + k)
        [audit] = (path / "replay.axioms.ok").read_text().splitlines()
        if not audit.startswith("axioms="):
            raise ValueError("missing axiom audit")
        axes = audit[7:].split(",") if audit[7:] else []
    else:
        raise ValueError(mode)
    return validate(
        {
            "kernels": dict.fromkeys(KERNELS, "accept"),
            "axioms": sorted(axes),
            "sha": os.environ["GITHUB_SHA"],
            "target": os.environ["TARGET"],
        }
    )


def compare(env):
    receipts = []
    for key in ["BAZEL", "LAKE"]:
        if env[key + "_STATUS"] != "success":
            raise ValueError(key + " failed or skipped")
        receipts.append(validate(json.loads(env[key])))
    if receipts[0] != receipts[1]:
        raise ValueError(f"replay disagreement: {receipts}")
    print("Bazel and Lake agree", receipts[0])


if __name__ == "__main__":
    if sys.argv[1] == "compare":
        compare(os.environ)
    else:
        print(
            "receipt="
            + json.dumps(read(Path(sys.argv[2]), sys.argv[1]), sort_keys=True)
        )
