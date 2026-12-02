import random
import cocotb
from cocotb.triggers import Timer

# Constants matching rtl/core/riscv_defs.svh
OP_LUI, OP_AUIPC, OP_JAL, OP_JALR = 0x37, 0x17, 0x6F, 0x67
OP_BRANCH, OP_LOAD, OP_STORE      = 0x63, 0x03, 0x23
OP_IMM, OP_REG, OP_FENCE, OP_SYS  = 0x13, 0x33, 0x0F, 0x73

IMM_I, IMM_S, IMM_B, IMM_U, IMM_J, IMM_Z = 0, 1, 2, 3, 4, 5
(ALU_ADD, ALU_SUB, ALU_AND, ALU_OR, ALU_XOR,
 ALU_SLL, ALU_SRL, ALU_SRA, ALU_SLT, ALU_SLTU, ALU_PASS_B) = range(11)
OP_A_RS1, OP_A_PC, OP_A_ZERO = 0, 1, 2
OP_B_RS2, OP_B_IMM = 0, 1
WB_ALU, WB_MEM, WB_PC4, WB_CSR = 0, 1, 2, 3
MEM_BYTE, MEM_HALF, MEM_WORD = 0, 1, 2
CSR_NONE, CSR_RW, CSR_RS, CSR_RC = 0, 1, 2, 3


def sext(val: int, bits: int) -> int:
    sign_bit = 1 << (bits - 1)
    return ((val & ((1 << bits) - 1)) ^ sign_bit) - sign_bit & 0xFFFFFFFF


def calc_imm(instr: int, imm_type: int) -> int:
    if imm_type == IMM_I:
        return sext((instr >> 20) & 0xFFF, 12)
    if imm_type == IMM_S:
        raw = (((instr >> 25) & 0x7F) << 5) | ((instr >> 7) & 0x1F)
        return sext(raw, 12)
    if imm_type == IMM_B:
        raw = (
            (((instr >> 31) & 0x1) << 12)
            | (((instr >> 7) & 0x1) << 11)
            | (((instr >> 25) & 0x3F) << 5)
            | (((instr >> 8) & 0xF) << 1)
        )
        return sext(raw, 13)
    if imm_type == IMM_U:
        return instr & 0xFFFFF000
    if imm_type == IMM_J:
        raw = (
            (((instr >> 31) & 0x1) << 20)
            | (((instr >> 12) & 0xFF) << 12)
            | (((instr >> 20) & 0x1) << 11)
            | (((instr >> 21) & 0x3FF) << 1)
        )
        return sext(raw, 21)
    if imm_type == IMM_Z:
        return (instr >> 15) & 0x1F
    return 0


# Table-driven golden model for RV32I + Zicsr + System instructions
OP_IMM_TABLE = {
    0: ALU_ADD, 2: ALU_SLT, 3: ALU_SLTU, 4: ALU_XOR, 6: ALU_OR, 7: ALU_AND,
}
OP_REG_TABLE = {
    (0, 0x00): ALU_ADD, (0, 0x20): ALU_SUB, (1, 0x00): ALU_SLL,
    (2, 0x00): ALU_SLT, (3, 0x00): ALU_SLTU, (4, 0x00): ALU_XOR,
    (5, 0x00): ALU_SRL, (5, 0x20): ALU_SRA, (6, 0x00): ALU_OR,
    (7, 0x00): ALU_AND,
}


def golden_decode(instr: int) -> dict:
    opcode = instr & 0x7F
    rd = (instr >> 7) & 0x1F
    funct3 = (instr >> 12) & 0x7
    rs1 = (instr >> 15) & 0x1F
    rs2 = (instr >> 20) & 0x1F
    funct7 = (instr >> 25) & 0x7F

    exp = {
        "rs1_addr_o": rs1, "rs2_addr_o": rs2, "rd_addr_o": rd,
        "uses_rs1_o": 0, "uses_rs2_o": 0,
        "imm_type_o": IMM_I, "alu_op_o": ALU_ADD,
        "op_a_sel_o": OP_A_RS1, "op_b_sel_o": OP_B_RS2,
        "reg_wen_o": 0, "wb_sel_o": WB_ALU,
        "mem_ren_o": 0, "mem_wen_o": 0, "mem_size_o": MEM_WORD, "mem_unsigned_o": 0,
        "is_branch_o": 0, "branch_op_o": 0, "is_jal_o": 0, "is_jalr_o": 0,
        "csr_en_o": 0, "csr_op_o": CSR_NONE, "csr_imm_o": 0,
        "is_ecall_o": 0, "is_ebreak_o": 0, "is_mret_o": 0, "is_illegal_o": 0,
    }

    if opcode == OP_LUI:
        exp.update(imm_type_o=IMM_U, alu_op_o=ALU_PASS_B, op_a_sel_o=OP_A_ZERO,
                   op_b_sel_o=OP_B_IMM, reg_wen_o=1, wb_sel_o=WB_ALU)
    elif opcode == OP_AUIPC:
        exp.update(imm_type_o=IMM_U, alu_op_o=ALU_ADD, op_a_sel_o=OP_A_PC,
                   op_b_sel_o=OP_B_IMM, reg_wen_o=1, wb_sel_o=WB_ALU)
    elif opcode == OP_JAL:
        exp.update(imm_type_o=IMM_J, is_jal_o=1, reg_wen_o=1, wb_sel_o=WB_PC4)
    elif opcode == OP_JALR:
        if funct3 == 0:
            exp.update(imm_type_o=IMM_I, uses_rs1_o=1, is_jalr_o=1, reg_wen_o=1, wb_sel_o=WB_PC4)
        else:
            exp["is_illegal_o"] = 1
    elif opcode == OP_BRANCH:
        if funct3 in (0, 1, 4, 5, 6, 7):
            exp.update(imm_type_o=IMM_B, uses_rs1_o=1, uses_rs2_o=1,
                       is_branch_o=1, branch_op_o=funct3)
        else:
            exp["is_illegal_o"] = 1
    elif opcode == OP_LOAD:
        if funct3 in (0, 1, 2, 4, 5):
            exp.update(imm_type_o=IMM_I, alu_op_o=ALU_ADD, op_a_sel_o=OP_A_RS1,
                       op_b_sel_o=OP_B_IMM, uses_rs1_o=1, mem_ren_o=1,
                       mem_size_o=(funct3 & 0x3), mem_unsigned_o=((funct3 >> 2) & 1),
                       reg_wen_o=1, wb_sel_o=WB_MEM)
        else:
            exp["is_illegal_o"] = 1
    elif opcode == OP_STORE:
        if funct3 in (0, 1, 2):
            exp.update(imm_type_o=IMM_S, alu_op_o=ALU_ADD, op_a_sel_o=OP_A_RS1,
                       op_b_sel_o=OP_B_IMM, uses_rs1_o=1, uses_rs2_o=1,
                       mem_wen_o=1, mem_size_o=(funct3 & 0x3))
        else:
            exp["is_illegal_o"] = 1
    elif opcode == OP_IMM:
        if funct3 in OP_IMM_TABLE:
            exp.update(imm_type_o=IMM_I, alu_op_o=OP_IMM_TABLE[funct3],
                       op_b_sel_o=OP_B_IMM, uses_rs1_o=1, reg_wen_o=1, wb_sel_o=WB_ALU)
        elif funct3 == 1 and funct7 == 0x00:
            exp.update(imm_type_o=IMM_I, alu_op_o=ALU_SLL, op_b_sel_o=OP_B_IMM,
                       uses_rs1_o=1, reg_wen_o=1, wb_sel_o=WB_ALU)
        elif funct3 == 5 and funct7 in (0x00, 0x20):
            exp.update(imm_type_o=IMM_I, alu_op_o=(ALU_SRL if funct7 == 0 else ALU_SRA),
                       op_b_sel_o=OP_B_IMM, uses_rs1_o=1, reg_wen_o=1, wb_sel_o=WB_ALU)
        else:
            exp["is_illegal_o"] = 1
    elif opcode == OP_REG:
        if (funct3, funct7) in OP_REG_TABLE:
            exp.update(alu_op_o=OP_REG_TABLE[(funct3, funct7)],
                       uses_rs1_o=1, uses_rs2_o=1, reg_wen_o=1, wb_sel_o=WB_ALU)
        else:
            exp["is_illegal_o"] = 1
    elif opcode == OP_FENCE:
        if funct3 != 0:
            exp["is_illegal_o"] = 1
    elif opcode == OP_SYS:
        if funct3 == 0:
            if instr == 0x00000073:
                exp["is_ecall_o"] = 1
            elif instr == 0x00100073:
                exp["is_ebreak_o"] = 1
            elif instr == 0x30200073:
                exp["is_mret_o"] = 1
            elif instr == 0x10500073:
                pass  # WFI -> NOP
            else:
                exp["is_illegal_o"] = 1
        elif funct3 in (1, 2, 3):
            exp.update(uses_rs1_o=1, csr_en_o=1, csr_op_o=(funct3 & 0x3),
                       csr_imm_o=0, reg_wen_o=1, wb_sel_o=WB_CSR)
        elif funct3 in (5, 6, 7):
            exp.update(imm_type_o=IMM_Z, csr_en_o=1, csr_op_o=(funct3 & 0x3),
                       csr_imm_o=1, reg_wen_o=1, wb_sel_o=WB_CSR)
        else:
            exp["is_illegal_o"] = 1
    else:
        exp["is_illegal_o"] = 1

    exp["imm_o"] = calc_imm(instr, exp["imm_type_o"])
    return exp


def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(imm, rs1, f3, rd, op):
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(imm, rs2, rs1, f3, op):
    return (((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | op


def enc_u(imm, rd, op):
    return (imm & 0xFFFFF000) | (rd << 7) | op


@cocotb.test()
async def test_all_rv32i_zicsr_and_illegal(dut):
    rng = random.Random(2026)
    vectors = []

    # 1. Every supported instruction with multiple random register/immediate operands
    for _ in range(30):
        rd, rs1, rs2 = rng.randrange(32), rng.randrange(32), rng.randrange(32)
        imm12 = rng.randrange(4096)
        imm20 = rng.randrange(1 << 20) << 12
        shamt = rng.randrange(32)

        # U-type & Jumps
        vectors.append(enc_u(imm20, rd, OP_LUI))
        vectors.append(enc_u(imm20, rd, OP_AUIPC))
        vectors.append((rng.randrange(1 << 25) << 7) | OP_JAL)
        vectors.append(enc_i(imm12, rs1, 0, rd, OP_JALR))

        # Branches (all 6)
        for f3 in (0, 1, 4, 5, 6, 7):
            vectors.append(enc_s(imm12, rs2, rs1, f3, OP_BRANCH))

        # Loads (all 5) & Stores (all 3)
        for f3 in (0, 1, 2, 4, 5):
            vectors.append(enc_i(imm12, rs1, f3, rd, OP_LOAD))
        for f3 in (0, 1, 2):
            vectors.append(enc_s(imm12, rs2, rs1, f3, OP_STORE))

        # OP-IMM (all 9)
        for f3 in (0, 2, 3, 4, 6, 7):
            vectors.append(enc_i(imm12, rs1, f3, rd, OP_IMM))
        vectors.append(enc_r(0x00, shamt, rs1, 1, rd, OP_IMM))
        vectors.append(enc_r(0x00, shamt, rs1, 5, rd, OP_IMM))
        vectors.append(enc_r(0x20, shamt, rs1, 5, rd, OP_IMM))

        # OP-REG (all 10)
        for (f3, f7) in OP_REG_TABLE:
            vectors.append(enc_r(f7, rs2, rs1, f3, rd, OP_REG))

        # FENCE & Zicsr (all 6)
        vectors.append(enc_i(imm12, rs1, 0, rd, OP_FENCE))
        for f3 in (1, 2, 3, 5, 6, 7):
            vectors.append(enc_i(imm12, rs1, f3, rd, OP_SYS))

    # Fixed system instructions (ECALL, EBREAK, MRET, WFI)
    vectors.extend([0x00000073, 0x00100073, 0x30200073, 0x10500073])

    # 2. Directed illegal instruction cases
    vectors.extend([
        0x00000000,                  # All-zero opcode
        0xFFFFFFFF,                  # All-ones opcode
        enc_i(0, 1, 1, 2, OP_JALR),  # JALR bad funct3
        enc_s(0, 1, 2, 2, OP_BRANCH),# Branch bad funct3=010
        enc_s(0, 1, 2, 3, OP_BRANCH),# Branch bad funct3=011
        enc_i(0, 1, 3, 2, OP_LOAD),  # Load bad funct3=011
        enc_i(0, 1, 6, 2, OP_LOAD),  # Load bad funct3=110
        enc_s(0, 1, 2, 3, OP_STORE), # Store bad funct3=011
        enc_r(0x20, 5, 1, 1, 2, OP_IMM),  # SLLI with bad funct7
        enc_r(0x01, 5, 1, 5, 2, OP_IMM),  # SRLI with bad funct7
        enc_r(0x01, 2, 1, 0, 3, OP_REG),  # MUL (M-ext not enabled)
        enc_r(0x20, 2, 1, 7, 3, OP_REG),  # AND with bad funct7
        enc_i(0, 0, 1, 0, OP_FENCE),      # FENCE.I (unsupported)
        enc_i(0, 1, 4, 2, OP_SYS),        # SYSTEM bad funct3=100
        0x10200073,                       # SRET (S-mode unsupported)
        0x000000F3,                       # ECALL with non-zero rd
    ])

    # 3. 500 completely random 32-bit words (fuzzes illegal + corner cases)
    for _ in range(500):
        vectors.append(rng.getrandbits(32))

    for instr in vectors:
        dut.instr_i.value = instr
        await Timer(1, unit="ns")

        exp = golden_decode(instr)
        for sig, exp_val in exp.items():
            got_val = int(getattr(dut, sig).value)
            assert got_val == exp_val, (
                f"MISMATCH on instr=0x{instr:08x}: "
                f"{sig} expected=0x{exp_val:x}, got=0x{got_val:x}"
            )

    dut._log.info(f"Checked {len(vectors)} instructions with 0 mismatches.")