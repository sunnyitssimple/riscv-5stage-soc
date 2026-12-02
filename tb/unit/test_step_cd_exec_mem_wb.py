import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

EXPECTED_REGS = {
    0:  0x00000000,  # x0 hardwired 0
    1:  0x10000000,  # lui x1, 0x10000
    2:  0x00000004,  # auipc x2, 0 @ PC=0x04
    3:  0x0000000F,  # addi 15
    4:  0xFFFFFFFB,  # addi -5
    5:  0x0000000A,  # add 15 + (-5) = 10
    6:  0x00000014,  # sub 15 - (-5) = 20
    7:  0xFFFFFFF4,  # xor
    8:  0xFFFFFFFF,  # or
    9:  0x0000000B,  # and
    10: 0x00000001,  # slt (-5 < 15)
    11: 0x00000000,  # sltu (0xFFFFFFFB < 15)
    12: 0x000000F0,  # slli 15 << 4
    13: 0xFFFFFFFD,  # srai -5 >>> 1 = -3
    14: 0x7FFFFFFD,  # srli 0xFFFFFFFB >> 1
    15: 0xCAFEBABE,  # lw from .data @ 0x10000000
    16: 0x0000000A,  # lw read-back of sw x5
    17: 0x00000014,  # lw read-back of sw x6
    18: 0xFFFFFFBE,  # lb sign-extended
    19: 0x000000BE,  # lbu zero-extended
    20: 0xFFFFCAFE,  # lh sign-extended
    21: 0x0000CAFE,  # lhu zero-extended
    22: 0x0000002A,  # addi 42
    23: 0x00000032,  # addi x22 + 8 = 50 (WB-to-ID bypass!)
    24: 0x00F00F00,  # lw read-back of sb + sh combination
}

EXPECTED_DMEM = {
    0: 0xCAFEBABE,  # 0x10000000 (.data init_word)
    1: 0x0000000A,  # 0x10000004 (sw x5)
    2: 0x00000014,  # 0x10000008 (sw x6)
    3: 0x00F00F00,  # 0x1000000C (sb @ +13, sh @ +14)
}


@cocotb.test()
async def test_step_cd_nop_padded_datapath(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    # Hold reset for 2 cycles
    dut.rst_n.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst_n.value = 1

    # Run 65 cycles (program is ~45 instructions + 5 pipeline stages)
    for _ in range(65):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")

    # Verify every architectural register written by the program
    for reg_idx, exp_val in EXPECTED_REGS.items():
        got_val = int(dut.u_core.u_regfile.regs[reg_idx].value)
        assert got_val == exp_val, (
            f"REG MISMATCH x{reg_idx}: expected=0x{exp_val:08x}, got=0x{got_val:08x}"
        )

    # Verify DMEM contents directly
    for word_idx, exp_word in EXPECTED_DMEM.items():
        got_word = int(dut.u_dmem.mem[word_idx].value)
        assert got_word == exp_word, (
            f"DMEM[{word_idx}] MISMATCH: expected=0x{exp_word:08x}, got=0x{got_word:08x}"
        )

    dut._log.info("Passed Steps C & D: all 25 registers and 4 DMEM words matched!")
