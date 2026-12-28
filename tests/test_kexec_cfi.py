# tests/test_kexec_cfi.py
"""kexec -e must not run a kCFI check on the jump to the relocation code.

r10 (#11): with CONFIG_CFI=y, machine_kexec+0x12c is `ldur w16, [x8, #-4]` with
x8 = kern_reloc (a physical address mapped only by the kexec idmap in TTBR0): the type
hash load hits the unmapped page before the relocation page -> level 3 translation fault,
oops, panic. Ours was __nocfi (r12 to r34). Linux 7.3.11 fixes it itself (bd37cca44, "arm64: kexec:
use a typed entry to fix kCFI oops"): the relocation code is typed, so the hash is on the mapped page.
"""
from pathlib import Path
import pytest

ROOT = Path(__file__).parent.parent
SRC = ROOT / "linux" / "arch" / "arm64" / "kernel" / "machine_kexec.c"


@pytest.mark.skipif(not SRC.exists(), reason="needs the linux/ checkout")
def test_relocation_code_has_a_cfi_type():
    reloc = SRC.with_name("relocate_kernel.S").read_text()
    assert "SYM_TYPED_FUNC_START(arm64_relocate_new_kernel)" in reloc
