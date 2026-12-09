import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

# Real RV32I program covering every format.
# Note: decoder always slices raw rs1=instr[19:15] and rs2=instr[24:20],
# while uses_rs1 / uses_rs2 gate whether those fields are actual register operands.
PROGRAM = [
    # (pc, word, expected_decode_dict)
    (0x00, 0x123450B7, dict(rs1=8, rs2=3,  rd=1,  uses_rs1=0, uses_rs2=0, imm=0x12345000, alu_op=10, reg_wen=1, mem_ren=0, mem_wen=0, is_br=0, is_jal=0)),
    (0x04, 0xFF008113, dict(rs1=1, rs2=16, rd=2,  uses_rs1=1, uses_rs2=0, imm=0xFFFFFFF0, alu_op=0,  reg_wen=1, mem_ren=0, mem_wen=0, is_br=0, is_jal=0)),
    (0x08, 0x002081B3, dict(rs1=1, rs2=2,  rd=3,  uses_rs1=1, uses_rs2=1, imm=0x00000002, alu_op=0,  reg_wen=1, mem_ren=0, mem_wen=0, is_br=0, is_jal=0)),
    (0x0C, 0x40110233, dict(rs1=2, rs2=1,  rd=4,  uses_rs1=1, uses_rs2=1, imm=0x00000401, alu_op=1,  reg_wen=1, mem_ren=0, mem_wen=0, is_br=0, is_jal=0)),
    (0x10, 0x0030A423, dict(rs1=1, rs2=3,  rd=8,  uses_rs1=1, uses_rs2=1, imm=0x00000008, alu_op=0,  reg_wen=0, mem_ren=0, mem_wen=1, is_br=0, is_jal=0)),
    (0x14, 0x0100A283, dict(rs1=1, rs2=16, rd=5,  uses_rs1=1, uses_rs2=0, imm=0x00000010, alu_op=0,  reg_wen=1, mem_ren=1, mem_wen=0, is_br=0, is_jal=0)),
    (0x18, 0x00208863, dict(rs1=1, rs2=2,  rd=16, uses_rs1=1, uses_rs2=1, imm=0x00000010, alu_op=0,  reg_wen=0, mem_ren=0, mem_wen=0, is_br=1, is_jal=0)),
    (0x1C, 0x020000EF, dict(rs1=0, rs2=0,  rd=1,  uses_rs1=0, uses_rs2=0, imm=0x00000020, alu_op=0,  reg_wen=1, mem_ren=0, mem_wen=0, is_br=0, is_jal=1)),
]


@cocotb.test()
async def test_step_ab_sequential_fetch_and_decode(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    # Hold reset for 2 cycles
    dut.rst_n.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)

    # Release reset right after clock edge
    await Timer(1, unit="ns")
    dut.rst_n.value = 1

    # Seed x1 and x2 in regfile to verify ID stage reads live register values
    dut.u_core.u_regfile.regs[1].value = 0x11112222
    dut.u_core.u_regfile.regs[2].value = 0x33334444

    # Cycle 1 after reset release: IF latches PC=0x00 and I0; IF/ID must still be invalid (bubble)
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert int(dut.u_core.if_valid.value) == 1, "IF did not become valid on Cycle 1"
    assert int(dut.u_core.pc_reg.value) == 0x00, f"IF pc_reg mismatch: 0x{int(dut.u_core.pc_reg.value):08x}"
    assert int(dut.u_core.if_id_valid.value) == 0, "IF/ID should be bubble on Cycle 1"

    # Cycles 2..9: Every instruction must appear in IF/ID at 1 per cycle (no gaps, no repeats)
    for idx, (exp_pc, exp_instr, exp_dec) in enumerate(PROGRAM):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")

        got_valid = int(dut.u_core.if_id_valid.value)
        got_pc    = int(dut.u_core.if_id_pc.value)
        got_instr = int(dut.u_core.if_id_instr.value)

        assert got_valid == 1, f"Instr {idx}: IF/ID valid dropped (gap detected!)"
        assert got_pc == exp_pc, (
            f"Instr {idx}: PC exp=0x{exp_pc:08x}, got=0x{got_pc:08x} "
            f"(pc_reg=0x{int(dut.u_core.pc_reg.value):08x}, imem_addr=0x{int(dut.u_core.imem_addr_o.value):08x})"
        )
        assert got_instr == exp_instr, f"Instr {idx}: instr exp=0x{exp_instr:08x}, got=0x{got_instr:08x}"

        # Step B: Verify decoded fields in ID stage against listing
        assert int(dut.u_core.id_rs1_addr.value) == exp_dec["rs1"], f"Instr {idx} rs1 mismatch"
        assert int(dut.u_core.id_rs2_addr.value) == exp_dec["rs2"], f"Instr {idx} rs2 mismatch"
        assert int(dut.u_core.id_rd_addr.value)  == exp_dec["rd"],  f"Instr {idx} rd mismatch"
        assert int(dut.u_core.id_uses_rs1.value) == exp_dec["uses_rs1"], f"Instr {idx} uses_rs1 mismatch"
        assert int(dut.u_core.id_uses_rs2.value) == exp_dec["uses_rs2"], f"Instr {idx} uses_rs2 mismatch"
        assert int(dut.u_core.id_imm.value)      == exp_dec["imm"], (
            f"Instr {idx} imm exp=0x{exp_dec['imm']:08x}, got=0x{int(dut.u_core.id_imm.value):08x}"
        )
        assert int(dut.u_core.id_alu_op.value)    == exp_dec["alu_op"],  f"Instr {idx} alu_op mismatch"
        assert int(dut.u_core.id_reg_wen.value)   == exp_dec["reg_wen"], f"Instr {idx} reg_wen mismatch"
        assert int(dut.u_core.id_mem_ren.value)   == exp_dec["mem_ren"], f"Instr {idx} mem_ren mismatch"
        assert int(dut.u_core.id_mem_wen.value)   == exp_dec["mem_wen"], f"Instr {idx} mem_wen mismatch"
        assert int(dut.u_core.id_is_branch.value) == exp_dec["is_br"],   f"Instr {idx} is_branch mismatch"
        assert int(dut.u_core.id_is_jal.value)    == exp_dec["is_jal"],  f"Instr {idx} is_jal mismatch"
        assert int(dut.u_core.id_is_illegal.value) == 0, f"Instr {idx} falsely flagged illegal"

        # Check register file read values on ADD x3, x1, x2 (PC=0x08)
        if exp_pc == 0x08:
            assert int(dut.u_core.id_rs1_data.value) == 0x11112222, "Regfile rs1 read mismatch"
            assert int(dut.u_core.id_rs2_data.value) == 0x33334444, "Regfile rs2 read mismatch"

    # Next cycle after program end: IMEM default NOP (0x00000013) arrives cleanly at PC=0x20
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert int(dut.u_core.if_id_pc.value) == 0x20
    assert int(dut.u_core.if_id_instr.value) == 0x00000013

    dut._log.info("Passed Step A (1-instr/cycle sync fetch) & Step B (ID decode + regfile)!")
