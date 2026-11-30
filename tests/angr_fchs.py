"""Check the defined x87 C1 result and ST(0) selection for AMD64 FCHS."""

import unittest

import angr


class FchsTest(unittest.TestCase):
    def test_c1_cleared_at_every_stack_top(self):
        # Every physical slot is finite and distinct.  The x87 tag bytes use
        # one for a full register, so this avoids the empty-stack path.
        values = tuple(0x3FF0000000000000 + slot for slot in range(8))
        packed = sum(value << (64 * slot) for slot, value in enumerate(values))
        project = angr.load_shellcode(bytes.fromhex("d9 e0 c3"), arch="amd64")

        for top in range(8):
            for incoming_c1 in (0, 1):
                with self.subTest(top=top, incoming_c1=incoming_c1):
                    state = project.factory.blank_state(addr=0)
                    state.options.discard(angr.options.UNICORN)
                    state.regs.fpreg = packed
                    state.regs.fptag = 0x0101010101010101
                    state.regs.ftop = top
                    state.regs.fc3210 = 0x4500 | (incoming_c1 << 9)

                    (after,) = project.factory.successors(state, num_inst=1).flat_successors
                    self.assertEqual(after.solver.eval_one(after.regs.rip), 2)
                    self.assertEqual(after.solver.eval_one(after.regs.ftop), top)
                    self.assertEqual(after.solver.eval_one(after.regs.fptag), 0x0101010101010101)
                    self.assertEqual(
                        after.solver.eval_one(after.regs.fpreg),
                        packed ^ (1 << (64 * top + 63)),
                    )
                    # C0, C2, and C3 are undefined by the ISA; only C1 is
                    # checked here, including when it started set.
                    self.assertEqual(after.solver.eval_one(after.regs.fc3210) & 0x200, 0)


if __name__ == "__main__":
    unittest.main()
