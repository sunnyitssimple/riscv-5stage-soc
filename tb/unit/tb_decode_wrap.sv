`timescale 1ns/1ps

module tb_decode_wrap (
    input  logic [31:0] instr_i,

    output logic [4:0]  rs1_addr_o,
    output logic [4:0]  rs2_addr_o,
    output logic [4:0]  rd_addr_o,
    output logic        uses_rs1_o,
    output logic        uses_rs2_o,
    output logic [2:0]  imm_type_o,
    output logic [31:0] imm_o,
    output logic [3:0]  alu_op_o,
    output logic [1:0]  op_a_sel_o,
    output logic        op_b_sel_o,
    output logic        reg_wen_o,
    output logic [1:0]  wb_sel_o,
    output logic        mem_ren_o,
    output logic        mem_wen_o,
    output logic [1:0]  mem_size_o,
    output logic        mem_unsigned_o,
    output logic        is_branch_o,
    output logic [2:0]  branch_op_o,
    output logic        is_jal_o,
    output logic        is_jalr_o,
    output logic        csr_en_o,
    output logic [1:0]  csr_op_o,
    output logic        csr_imm_o,
    output logic        is_ecall_o,
    output logic        is_ebreak_o,
    output logic        is_mret_o,
    output logic        is_illegal_o
);
    decoder u_dec (
        .instr_i        (instr_i),
        .rs1_addr_o     (rs1_addr_o),
        .rs2_addr_o     (rs2_addr_o),
        .rd_addr_o      (rd_addr_o),
        .uses_rs1_o     (uses_rs1_o),
        .uses_rs2_o     (uses_rs2_o),
        .imm_type_o     (imm_type_o),
        .alu_op_o       (alu_op_o),
        .op_a_sel_o     (op_a_sel_o),
        .op_b_sel_o     (op_b_sel_o),
        .reg_wen_o      (reg_wen_o),
        .wb_sel_o       (wb_sel_o),
        .mem_ren_o      (mem_ren_o),
        .mem_wen_o      (mem_wen_o),
        .mem_size_o     (mem_size_o),
        .mem_unsigned_o (mem_unsigned_o),
        .is_branch_o    (is_branch_o),
        .branch_op_o    (branch_op_o),
        .is_jal_o       (is_jal_o),
        .is_jalr_o      (is_jalr_o),
        .csr_en_o       (csr_en_o),
        .csr_op_o       (csr_op_o),
        .csr_imm_o      (csr_imm_o),
        .is_ecall_o     (is_ecall_o),
        .is_ebreak_o    (is_ebreak_o),
        .is_mret_o      (is_mret_o),
        .is_illegal_o   (is_illegal_o)
    );

    imm_gen u_imm (
        .instr_i    (instr_i),
        .imm_type_i (imm_type_o),
        .imm_o      (imm_o)
    );
endmodule