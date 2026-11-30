"""Check that an ignored X prefix bit does not change PCLMUL register operands."""

import unittest

import archinfo
import pyvex


ADDRESS = 0x401000


class PclmulRegisterRexXTest(unittest.TestCase):
    def setUp(self):
        self.arch = archinfo.ArchAMD64()

    def lift(self, encoding):
        code = bytes.fromhex(encoding)
        block = pyvex.IRSB(code, ADDRESS, self.arch, num_inst=1)
        self.assertEqual(block.instructions, 1)
        self.assertEqual(block.size, len(code))
        self.assertEqual(block.jumpkind, "Ijk_Boring")
        self.assertTrue(block.typecheck())
        return block

    def reads(self, block):
        return {
            expr.offset for expr in block.expressions
            if isinstance(expr, pyvex.expr.Get)
        }

    def test_register_modrm_ignores_x_for_legacy_and_vex128(self):
        # Each pair differs only in the X bit of REX or three-byte VEX.
        # The low and high legacy cases distinguish xmm17/xmm31 from the
        # architectural xmm1/xmm15 sources; VEX.128 shares the same helper.
        for name, without_x, with_x, source, wrong_source in (
            ("legacy-low", "66400f3a44c100", "66420f3a44c100", "xmm1", "xmm17"),
            ("legacy-high", "66450f3a44ffff", "66470f3a44ffff", "xmm15", "xmm31"),
            ("vex128-high", "c4430144ffff", "c4030144ffff", "xmm15", "xmm31"),
        ):
            with self.subTest(name=name):
                ordinary = self.lift(without_x)
                ignored_x = self.lift(with_x)
                self.assertEqual(str(ordinary), str(ignored_x))
                self.assertIn(self.arch.get_register_offset(source), self.reads(ignored_x))
                self.assertNotIn(
                    self.arch.get_register_offset(wrong_source), self.reads(ignored_x),
                )

    def test_x_still_extends_sib_memory_index(self):
        # PCLMULQDQ xmm0, [rax+r12], 0: X=1 changes the SIB index from
        # the no-index encoding to r12.  The register-only repair must not
        # clear X on a memory ModRM form.
        without_x = self.lift("66400f3a44042000")
        with_x = self.lift("66420f3a44042000")
        self.assertNotEqual(str(without_x), str(with_x))
        self.assertNotIn(self.arch.get_register_offset("r12"), self.reads(without_x))
        self.assertIn(self.arch.get_register_offset("r12"), self.reads(with_x))


if __name__ == "__main__":
    unittest.main()
