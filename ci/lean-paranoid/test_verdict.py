import json
import os
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from verdict import KERNELS, compare, read


class Receipt(unittest.TestCase):
    def test_gate(self):
        os.environ.update(GITHUB_SHA="sha", TARGET="Ayxg")
        with TemporaryDirectory() as directory:
            root = Path(directory)
            log = root / "lake.log"
            accepts = [k + " kernel accepts the solution" for k in KERNELS.values()]
            log.write_text("\n".join(accepts + ["Uses axioms: propext, Quot.sound"]))
            for k in KERNELS:
                (root / f"replay.{k}.ok").write_text(k + "\n")
            audit = root / "replay.axioms.ok"
            audit.write_text("axioms=Quot.sound,propext\n")
            env = {
                "BAZEL_STATUS": "success",
                "LAKE_STATUS": "success",
                "BAZEL": json.dumps(read(root, "bazel")),
                "LAKE": json.dumps(read(log, "lake")),
            }
            compare(env)
            for side in ("BAZEL", "LAKE"):
                for state in ["failure", "cancelled", "skipped", ""]:
                    with self.assertRaises(ValueError):
                        compare({**env, side + "_STATUS": state})
                for key, bad in [
                    ("sha", "other"),
                    ("target", "other"),
                    ("axioms", []),
                    ("axioms", ["sorryAx"]),
                    ("kernels", {}),
                ]:
                    with self.assertRaises(ValueError):
                        compare(
                            {
                                **env,
                                side: json.dumps({**json.loads(env[side]), key: bad}),
                            }
                        )
                with self.assertRaises(ValueError):
                    compare({**env, side: ""})
            for i, k in enumerate(KERNELS):
                marker = root / f"replay.{k}.ok"
                marker.unlink()
                with self.assertRaises(FileNotFoundError):
                    read(root, "bazel")
                marker.write_text("failure\n")
                with self.assertRaises(ValueError):
                    read(root, "bazel")
                marker.write_text(k + "\n")
                log.write_text(
                    "\n".join(accepts[:i] + accepts[i + 1 :] + ["Uses no axioms"])
                )
                with self.assertRaises(ValueError):
                    read(log, "lake")
            audit.write_text("")
            with self.assertRaises(ValueError):
                read(root, "bazel")


if __name__ == "__main__":
    unittest.main()
