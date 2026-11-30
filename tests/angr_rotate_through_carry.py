"""Check AMD64 rotate-through-carry flags in the shared Angr runtime."""

import unittest

import angr
from angr import claripy


class RotateThroughCarryTest(unittest.TestCase):
    def test_overflow_is_preserved_at_masked_zero_and_updated_at_one(self):
        # STC; ADC RAX,0x801 gives signed overflow and no carry from this RAX.
        setup = bytes.fromhex("f9 48 15 01 08 00 00")
        seto_dl = bytes.fromhex("0f 90 c2")
        for bits, encoding, mask in (
            (8, "d2", 31),
            (16, "66 d3", 31),
            (32, "d3", 31),
            (64, "48 d3", 63),
        ):
            for mnemonic, modrm in (("RCL", 0xD3), ("RCR", 0xDB)):
                with self.subTest(bits=bits, mnemonic=mnemonic):
                    rotate = bytes.fromhex(encoding) + bytes([modrm])
                    project = angr.load_shellcode(setup + rotate + seto_dl, arch="amd64")
                    state = project.factory.blank_state(addr=0)
                    state.options.discard(angr.options.UNICORN)
                    state.regs.cc_op = state.regs.cc_dep1 = state.regs.cc_dep2 = state.regs.cc_ndep = 0
                    state.regs.rax = 0x7FFFFFFFFFFFF7FE
                    state.regs.rbx = state.regs.rdx = 0
                    count = claripy.BVS("count", 8)
                    state.regs.rcx = count.zero_extend(56)

                    (after,) = project.factory.successors(state, num_inst=4).flat_successors
                    # Zero preserves ADC's OF; one recomputes OF from zero operand and CF.
                    for effective, expected in ((0, 1), (1, 0)):
                        masked_count = (count & mask) == effective
                        self.assertEqual(
                            after.solver.eval_one(after.regs.dl, extra_constraints=(masked_count,)),
                            expected,
                        )


if __name__ == "__main__":
    unittest.main()
