import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

EXPECTED_REGS = {
    0:  0x00000000,
    1:  0x10000000,
    2:  10,
    3:  15,
    4:  25,
    5:  50,
    6:  200,
    7:  201,
    8:  7,
    9:  0x55,
    10: 0x55,
    11: 0xAA,
    12: 0x77,
    13: 0x77,
    14: 0x77,
    15: 1,
    16: 0x78,
    17: 0xFFFFFFFF,
    18: 1,
    19: 0x3F,
    20: 0x55,
    21: 15,
    22: 0,
    # x23 checked separately (JAL link address != 0 and 4-byte aligned)
    24: 30,
    25: 0,           # Wrong-path & branch-fail canary must stay 0!
    26: 0x817AFE05,
    27: 0xFFFFFFFE,
    28: 0x000000FE,
    29: 0xFFFF817A,
    30: 0x0000817A,
    31: 0x00550105,
}

EXPECTED_DMEM = {
    0: 0x00000055,
    1: 0x00000077,
    2: 0x00000077,
    4: 0x00000000,   # Wrong-path store canary must stay 0!
    6: 0x00550105,
}


@cocotb.test()
async def test_step_efgh_hazards_and_control_flow(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    dut.rst_n.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst_n.value = 1

    # Run 220 cycles so the entire program + loop finishes and reaches done_loop
    for _ in range(220):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")

    for reg_idx, exp_val in EXPECTED_REGS.items():
        got_val = int(dut.u_core.u_regfile.regs[reg_idx].value)
        assert got_val == exp_val, (
            f"REG MISMATCH x{reg_idx}: expected=0x{exp_val:08x}, got=0x{got_val:08x}"
        )

    # Verify JAL saved a non-zero, 4-byte aligned link address into x23
    x23 = int(dut.u_core.u_regfile.regs[23].value)
    assert x23 != 0 and (x23 & 0x3) == 0, f"Invalid JAL link address in x23: 0x{x23:08x}"

    for word_idx, exp_word in EXPECTED_DMEM.items():
        got_word = int(dut.u_dmem.mem[word_idx].value)
        assert got_word == exp_word, (
            f"DMEM[{word_idx}] MISMATCH: expected=0x{exp_word:08x}, got=0x{got_word:08x}"
        )

    dut._log.info(
        f"Passed Steps E-H! All 31 registers (x23=0x{x23:08x}) and DMEM checks matched."
    )
