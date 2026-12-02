module riscv_core #(
    parameter logic [31:0] RESET_PC = 32'h0000_0000
) (
    input  logic        clk,
    input  logic        rst_n,

    // Instruction memory interface (next-PC synchronous BRAM addressing)
    output logic [31:0] imem_addr_o,
    input  logic [31:0] imem_rdata_i,

    // Data memory interface (split read/write ports; wired in Steps C & D)
    output logic        dmem_ren_o,
    output logic [31:0] dmem_raddr_o,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] dmem_rdata_i,
    /* verilator lint_on UNUSEDSIGNAL */

    output logic        dmem_wen_o,
    output logic [31:0] dmem_waddr_o,
    output logic [31:0] dmem_wdata_o,
    output logic [3:0]  dmem_wstrb_o,

    // Machine timer interrupt input (wired in CP2)
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic        timer_irq_i
    /* verilator lint_on UNUSEDSIGNAL */
);
    `include "riscv_defs.svh"

    // =========================================================================
    // Stage 1: Instruction Fetch (IF) — Next-PC Addressing
    // =========================================================================
    logic        if_valid;
    logic [31:0] pc_reg;
    logic [31:0] next_pc;

    // Stall/flush control placeholders (driven by hazard_unit in Step 12)
    logic stall_pc;
    logic stall_if_id;
    logic flush_if_id;

    assign stall_pc    = 1'b0;
    assign stall_if_id = 1'b0;
    assign flush_if_id = 1'b0;

    always_comb begin
        if (!if_valid) begin
            next_pc = RESET_PC;
        end else if (stall_pc) begin
            next_pc = pc_reg;
        end else begin
            next_pc = pc_reg + 32'd4;
        end
    end

    assign imem_addr_o = next_pc;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            if_valid <= 1'b0;
            pc_reg   <= RESET_PC;
        end else begin
            if_valid <= 1'b1;
            pc_reg   <= next_pc;
        end
    end

// =========================================================================
    // IF/ID Pipeline Register
    // =========================================================================
    /* verilator lint_off UNUSEDSIGNAL */
    // Consumed by ID/EX pipeline register in Step 11
    logic        if_id_valid;
    logic [31:0] if_id_pc;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [31:0] if_id_instr;
    
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            if_id_valid <= 1'b0;
            if_id_pc    <= 32'b0;
            if_id_instr <= 32'h0000_0013; // NOP
        end else if (flush_if_id) begin
            if_id_valid <= 1'b0;
            if_id_pc    <= 32'b0;
            if_id_instr <= 32'h0000_0013;
        end else if (!stall_if_id) begin
            if_id_valid <= if_valid;
            if_id_pc    <= pc_reg;
            if_id_instr <= imem_rdata_i;
        end
    end

    // =========================================================================
    // Stage 2: Instruction Decode (ID) + Register File
    // =========================================================================
    /* verilator lint_off UNUSEDSIGNAL */
    // Connected into ID/EX pipeline register in Step 11 (Steps C & D)
    logic [4:0]  id_rs1_addr;
    logic [4:0]  id_rs2_addr;
    logic [4:0]  id_rd_addr;
    logic        id_uses_rs1;
    logic        id_uses_rs2;
    logic [2:0]  id_imm_type;
    logic [31:0] id_imm;
    logic [3:0]  id_alu_op;
    logic [1:0]  id_op_a_sel;
    logic        id_op_b_sel;
    logic        id_reg_wen;
    logic [1:0]  id_wb_sel;
    logic        id_mem_ren;
    logic        id_mem_wen;
    logic [1:0]  id_mem_size;
    logic        id_mem_unsigned;
    logic        id_is_branch;
    logic [2:0]  id_branch_op;
    logic        id_is_jal;
    logic        id_is_jalr;
    logic        id_csr_en;
    logic [1:0]  id_csr_op;
    logic        id_csr_imm;
    logic        id_is_ecall;
    logic        id_is_ebreak;
    logic        id_is_mret;
    logic        id_is_illegal;

    logic [31:0] id_rs1_data;
    logic [31:0] id_rs2_data;
    /* verilator lint_on UNUSEDSIGNAL */

    decoder u_decoder (
        .instr_i        (if_id_instr),
        .rs1_addr_o     (id_rs1_addr),
        .rs2_addr_o     (id_rs2_addr),
        .rd_addr_o      (id_rd_addr),
        .uses_rs1_o     (id_uses_rs1),
        .uses_rs2_o     (id_uses_rs2),
        .imm_type_o     (id_imm_type),
        .alu_op_o       (id_alu_op),
        .op_a_sel_o     (id_op_a_sel),
        .op_b_sel_o     (id_op_b_sel),
        .reg_wen_o      (id_reg_wen),
        .wb_sel_o       (id_wb_sel),
        .mem_ren_o      (id_mem_ren),
        .mem_wen_o      (id_mem_wen),
        .mem_size_o     (id_mem_size),
        .mem_unsigned_o (id_mem_unsigned),
        .is_branch_o    (id_is_branch),
        .branch_op_o    (id_branch_op),
        .is_jal_o       (id_is_jal),
        .is_jalr_o      (id_is_jalr),
        .csr_en_o       (id_csr_en),
        .csr_op_o       (id_csr_op),
        .csr_imm_o      (id_csr_imm),
        .is_ecall_o     (id_is_ecall),
        .is_ebreak_o    (id_is_ebreak),
        .is_mret_o      (id_is_mret),
        .is_illegal_o   (id_is_illegal)
    );

    imm_gen u_imm_gen (
        .instr_i    (if_id_instr),
        .imm_type_i (id_imm_type),
        .imm_o      (id_imm)
    );

    // WB writeback signals (tied off until Step 11 connects MEM/WB)
    logic        wb_reg_wen;
    logic [4:0]  wb_rd_addr;
    logic [31:0] wb_rd_data;

    assign wb_reg_wen = 1'b0;
    assign wb_rd_addr = 5'd0;
    assign wb_rd_data = 32'b0;

    regfile u_regfile (
        .clk        (clk),
        .rst_n      (rst_n),
        .rs1_addr_i (id_rs1_addr),
        .rs1_data_o (id_rs1_data),
        .rs2_addr_i (id_rs2_addr),
        .rs2_data_o (id_rs2_data),
        .wen_i      (wb_reg_wen),
        .waddr_i    (wb_rd_addr),
        .wdata_i    (wb_rd_data)
    );

    // Data memory outputs tied off cleanly until Step 11 (Steps C & D)
    assign dmem_ren_o   = 1'b0;
    assign dmem_raddr_o = 32'b0;
    assign dmem_wen_o   = 1'b0;
    assign dmem_waddr_o = 32'b0;
    assign dmem_wdata_o = 32'b0;
    assign dmem_wstrb_o = 4'b0;
endmodule
