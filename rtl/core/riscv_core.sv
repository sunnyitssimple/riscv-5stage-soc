module riscv_core #(
    parameter logic [31:0] RESET_PC = 32'h0000_0000
) (
    input  logic        clk,
    input  logic        rst_n,

    // Instruction memory interface (next-PC synchronous BRAM addressing)
    output logic [31:0] imem_addr_o,
    input  logic [31:0] imem_rdata_i,

    // Data memory interface (split read/write ports for sync dual-port BRAM)
    output logic        dmem_ren_o,
    output logic [31:0] dmem_raddr_o,
    input  logic [31:0] dmem_rdata_i,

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
    // Pipeline Control Signals (driven by hazard_unit in Step 12)
    // =========================================================================
    logic stall_pc;
    logic stall_if_id;
    logic stall_id_ex;
    logic flush_if_id;
    logic flush_id_ex;
    logic flush_ex_mem;

    assign stall_pc     = 1'b0;
    assign stall_if_id  = 1'b0;
    assign stall_id_ex  = 1'b0;
    assign flush_if_id  = 1'b0;
    assign flush_id_ex  = 1'b0;
    assign flush_ex_mem = 1'b0;

    // =========================================================================
    // Stage 1: Instruction Fetch (IF) — Next-PC Addressing
    // =========================================================================
    logic        if_valid;
    logic [31:0] pc_reg;
    logic [31:0] next_pc;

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
    logic        if_id_valid;
    logic [31:0] if_id_pc;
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
    logic [4:0]  id_rs1_addr;
    logic [4:0]  id_rs2_addr;
    logic [4:0]  id_rd_addr;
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
    logic [31:0] id_rs1_data;
    logic [31:0] id_rs2_data;

    /* verilator lint_off UNUSEDSIGNAL */
    // Connected in Step 12 (hazards/branches) and CP2 (CSRs/traps)
    logic        id_uses_rs1;
    logic        id_uses_rs2;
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

    // WB-stage writeback signals declared ahead for regfile port wiring
    logic        wb_reg_wen;
    logic [4:0]  wb_rd_addr;
    logic [31:0] wb_rd_data;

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

    // =========================================================================
    // ID/EX Pipeline Register
    // =========================================================================
    logic        id_ex_valid;
    logic [31:0] id_ex_pc;
    logic [31:0] id_ex_instr;
    /* verilator lint_off UNUSEDSIGNAL */
    // Consumed by forwarding_unit in Step 12
    logic [4:0]  id_ex_rs1_addr;
    logic [4:0]  id_ex_rs2_addr;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [4:0]  id_ex_rd_addr;
    logic [31:0] id_ex_rs1_data;
    logic [31:0] id_ex_rs2_data;
    logic [31:0] id_ex_imm;
    logic [3:0]  id_ex_alu_op;
    logic [1:0]  id_ex_op_a_sel;
    logic        id_ex_op_b_sel;
    logic        id_ex_reg_wen;
    logic [1:0]  id_ex_wb_sel;
    logic        id_ex_mem_ren;
    logic        id_ex_mem_wen;
    logic [1:0]  id_ex_mem_size;
    logic        id_ex_mem_unsigned;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            id_ex_valid        <= 1'b0;
            id_ex_pc           <= 32'b0;
            id_ex_instr        <= 32'h0000_0013;
            id_ex_rs1_addr     <= 5'd0;
            id_ex_rs2_addr     <= 5'd0;
            id_ex_rd_addr      <= 5'd0;
            id_ex_rs1_data     <= 32'b0;
            id_ex_rs2_data     <= 32'b0;
            id_ex_imm          <= 32'b0;
            id_ex_alu_op       <= ALU_ADD;
            id_ex_op_a_sel     <= OP_A_RS1;
            id_ex_op_b_sel     <= OP_B_RS2;
            id_ex_reg_wen      <= 1'b0;
            id_ex_wb_sel       <= WB_ALU;
            id_ex_mem_ren      <= 1'b0;
            id_ex_mem_wen      <= 1'b0;
            id_ex_mem_size     <= MEM_WORD;
            id_ex_mem_unsigned <= 1'b0;
        end else if (flush_id_ex) begin
            id_ex_valid        <= 1'b0;
            id_ex_pc           <= 32'b0;
            id_ex_instr        <= 32'h0000_0013;
            id_ex_rs1_addr     <= 5'd0;
            id_ex_rs2_addr     <= 5'd0;
            id_ex_rd_addr      <= 5'd0;
            id_ex_rs1_data     <= 32'b0;
            id_ex_rs2_data     <= 32'b0;
            id_ex_imm          <= 32'b0;
            id_ex_alu_op       <= ALU_ADD;
            id_ex_op_a_sel     <= OP_A_RS1;
            id_ex_op_b_sel     <= OP_B_RS2;
            id_ex_reg_wen      <= 1'b0;
            id_ex_wb_sel       <= WB_ALU;
            id_ex_mem_ren      <= 1'b0;
            id_ex_mem_wen      <= 1'b0;
            id_ex_mem_size     <= MEM_WORD;
            id_ex_mem_unsigned <= 1'b0;
        end else if (!stall_id_ex) begin
            id_ex_valid        <= if_id_valid;
            id_ex_pc           <= if_id_pc;
            id_ex_instr        <= if_id_instr;
            id_ex_rs1_addr     <= id_rs1_addr;
            id_ex_rs2_addr     <= id_rs2_addr;
            id_ex_rd_addr      <= id_rd_addr;
            id_ex_rs1_data     <= id_rs1_data;
            id_ex_rs2_data     <= id_rs2_data;
            id_ex_imm          <= id_imm;
            id_ex_alu_op       <= id_alu_op;
            id_ex_op_a_sel     <= id_op_a_sel;
            id_ex_op_b_sel     <= id_op_b_sel;
            id_ex_reg_wen      <= if_id_valid && id_reg_wen;
            id_ex_wb_sel       <= id_wb_sel;
            id_ex_mem_ren      <= if_id_valid && id_mem_ren;
            id_ex_mem_wen      <= if_id_valid && id_mem_wen;
            id_ex_mem_size     <= id_mem_size;
            id_ex_mem_unsigned <= id_mem_unsigned;
        end
    end

    // =========================================================================
    // Stage 3: Execute (EX) — ALU & Load Address Presentation
    // =========================================================================
    logic [31:0] ex_op_a;
    logic [31:0] ex_op_b;
    logic [31:0] ex_alu_result;
    logic [31:0] ex_pc_plus4;

    always_comb begin
        case (id_ex_op_a_sel)
            OP_A_RS1:  ex_op_a = id_ex_rs1_data;
            OP_A_PC:   ex_op_a = id_ex_pc;
            OP_A_ZERO: ex_op_a = 32'b0;
            default:   ex_op_a = id_ex_rs1_data;
        endcase
    end

    assign ex_op_b     = (id_ex_op_b_sel == OP_B_IMM) ? id_ex_imm : id_ex_rs2_data;
    assign ex_pc_plus4 = id_ex_pc + 32'd4;

    alu u_alu (
        .op_a_i   (ex_op_a),
        .op_b_i   (ex_op_b),
        .alu_op_i (id_ex_alu_op),
        .result_o (ex_alu_result)
    );

    // Present load address in EX so synchronous BRAM data arrives in MEM
    assign dmem_ren_o   = id_ex_valid && id_ex_mem_ren;
    assign dmem_raddr_o = ex_alu_result;

    // =========================================================================
    // EX/MEM Pipeline Register
    // =========================================================================
    logic        ex_mem_valid;
    logic [31:0] ex_mem_pc;
    logic [31:0] ex_mem_instr;
    logic [4:0]  ex_mem_rd_addr;
    logic [31:0] ex_mem_alu_result;
    logic [31:0] ex_mem_store_data;
    logic [31:0] ex_mem_pc_plus4;
    logic        ex_mem_reg_wen;
    logic [1:0]  ex_mem_wb_sel;
    logic        ex_mem_mem_ren;
    logic        ex_mem_mem_wen;
    logic [1:0]  ex_mem_mem_size;
    logic        ex_mem_mem_unsigned;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_mem_valid        <= 1'b0;
            ex_mem_pc           <= 32'b0;
            ex_mem_instr        <= 32'h0000_0013;
            ex_mem_rd_addr      <= 5'd0;
            ex_mem_alu_result   <= 32'b0;
            ex_mem_store_data   <= 32'b0;
            ex_mem_pc_plus4     <= 32'b0;
            ex_mem_reg_wen      <= 1'b0;
            ex_mem_wb_sel       <= WB_ALU;
            ex_mem_mem_ren      <= 1'b0;
            ex_mem_mem_wen      <= 1'b0;
            ex_mem_mem_size     <= MEM_WORD;
            ex_mem_mem_unsigned <= 1'b0;
        end else if (flush_ex_mem) begin
            ex_mem_valid        <= 1'b0;
            ex_mem_pc           <= 32'b0;
            ex_mem_instr        <= 32'h0000_0013;
            ex_mem_rd_addr      <= 5'd0;
            ex_mem_alu_result   <= 32'b0;
            ex_mem_store_data   <= 32'b0;
            ex_mem_pc_plus4     <= 32'b0;
            ex_mem_reg_wen      <= 1'b0;
            ex_mem_wb_sel       <= WB_ALU;
            ex_mem_mem_ren      <= 1'b0;
            ex_mem_mem_wen      <= 1'b0;
            ex_mem_mem_size     <= MEM_WORD;
            ex_mem_mem_unsigned <= 1'b0;
        end else begin
            ex_mem_valid        <= id_ex_valid;
            ex_mem_pc           <= id_ex_pc;
            ex_mem_instr        <= id_ex_instr;
            ex_mem_rd_addr      <= id_ex_rd_addr;
            ex_mem_alu_result   <= ex_alu_result;
            ex_mem_store_data   <= id_ex_rs2_data;
            ex_mem_pc_plus4     <= ex_pc_plus4;
            ex_mem_reg_wen      <= id_ex_valid && id_ex_reg_wen;
            ex_mem_wb_sel       <= id_ex_wb_sel;
            ex_mem_mem_ren      <= id_ex_valid && id_ex_mem_ren;
            ex_mem_mem_wen      <= id_ex_valid && id_ex_mem_wen;
            ex_mem_mem_size     <= id_ex_mem_size;
            ex_mem_mem_unsigned <= id_ex_mem_unsigned;
        end
    end

    // =========================================================================
    // Stage 4: Memory / Commit (MEM) — Load/Store Unit & WB Data Mux
    // =========================================================================
    logic [31:0] mem_load_data;
    logic [31:0] mem_wb_data_next;
    /* verilator lint_off UNUSEDSIGNAL */
    // Wired to trap_controller in CP2
    logic        mem_load_misaligned;
    logic        mem_store_misaligned;
    /* verilator lint_on UNUSEDSIGNAL */

    lsu u_lsu (
        .valid_i            (ex_mem_valid),
        .mem_ren_i          (ex_mem_mem_ren),
        .mem_wen_i          (ex_mem_mem_wen),
        .mem_size_i         (ex_mem_mem_size),
        .mem_unsigned_i     (ex_mem_mem_unsigned),
        .trap_squash_i      (1'b0),
        .addr_i             (ex_mem_alu_result),
        .store_data_i       (ex_mem_store_data),
        .mem_rdata_i        (dmem_rdata_i),
        .load_data_o        (mem_load_data),
        .dmem_wen_o         (dmem_wen_o),
        .dmem_waddr_o       (dmem_waddr_o),
        .dmem_wdata_o       (dmem_wdata_o),
        .dmem_wstrb_o       (dmem_wstrb_o),
        .load_misaligned_o  (mem_load_misaligned),
        .store_misaligned_o (mem_store_misaligned)
    );

    always_comb begin
        case (ex_mem_wb_sel)
            WB_ALU:  mem_wb_data_next = ex_mem_alu_result;
            WB_MEM:  mem_wb_data_next = mem_load_data;
            WB_PC4:  mem_wb_data_next = ex_mem_pc_plus4;
            WB_CSR:  mem_wb_data_next = 32'b0; // Wired in CP2
            default: mem_wb_data_next = ex_mem_alu_result;
        endcase
    end

    // =========================================================================
    // MEM/WB Pipeline Register & Stage 5: Write-Back (WB)
    // =========================================================================
    logic        mem_wb_valid;
    /* verilator lint_off UNUSEDSIGNAL */
    // Consumed by retirement monitor (Step 13) and RVFI
    logic [31:0] mem_wb_pc;
    logic [31:0] mem_wb_instr;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [4:0]  mem_wb_rd_addr;
    logic [31:0] mem_wb_data;
    logic        mem_wb_reg_wen;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_wb_valid   <= 1'b0;
            mem_wb_pc      <= 32'b0;
            mem_wb_instr   <= 32'h0000_0013;
            mem_wb_rd_addr <= 5'd0;
            mem_wb_data    <= 32'b0;
            mem_wb_reg_wen <= 1'b0;
        end else begin
            mem_wb_valid   <= ex_mem_valid;
            mem_wb_pc      <= ex_mem_pc;
            mem_wb_instr   <= ex_mem_instr;
            mem_wb_rd_addr <= ex_mem_rd_addr;
            mem_wb_data    <= mem_wb_data_next;
            mem_wb_reg_wen <= ex_mem_valid && ex_mem_reg_wen;
        end
    end

    assign wb_reg_wen = mem_wb_valid && mem_wb_reg_wen;
    assign wb_rd_addr = mem_wb_rd_addr;
    assign wb_rd_data = mem_wb_data;
endmodule
