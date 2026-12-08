module riscv_core #(
    parameter logic [31:0] RESET_PC = 32'h0000_0000
) (
    input  logic        clk,
    input  logic        rst_n,

    // Instruction memory interface (next-PC synchronous BRAM addressing)
    output logic [31:0] imem_addr_o,
    input  logic [31:0] imem_rdata_i,

    // Data memory / MMIO interface (split read/write ports)
    output logic        dmem_ren_o,
    output logic [31:0] dmem_raddr_o,
    input  logic [31:0] dmem_rdata_i,

    output logic        dmem_wen_o,
    output logic [31:0] dmem_waddr_o,
    output logic [31:0] dmem_wdata_o,
    output logic [3:0]  dmem_wstrb_o,

    // Machine timer interrupt input (from CLINT -> mip.MTIP)
    input  logic        timer_irq_i
`ifdef FORMAL
    ,
    output logic        rvfi_valid_o,
    output logic [31:0] rvfi_instr_o,
    output logic [31:0] rvfi_pc_rdata_o,
    output logic [31:0] rvfi_pc_wdata_o,
    output logic [31:0] rvfi_rs1_rdata_o,
    output logic [31:0] rvfi_rs2_rdata_o,
    output logic [4:0]  rvfi_rd_addr_o,
    output logic [31:0] rvfi_rd_wdata_o,
    output logic [31:0] rvfi_mem_addr_o,
    output logic [31:0] rvfi_mem_rdata_o,
    output logic [31:0] rvfi_mem_wdata_o,
    output logic [3:0]  rvfi_mem_wstrb_o,
    output logic        rvfi_trap_o,
    output logic [31:0] rvfi_trap_pc_o
`endif
);
    `include "riscv_defs.svh"

    // =========================================================================
    // Pipeline Control & Trap Signals
    // =========================================================================
    logic        stall_pc;
    logic        stall_if_id;
    logic        stall_id_ex;
    logic        flush_if_id;
    logic        flush_id_ex;
    logic        flush_ex_mem;

    logic        ex_redirect;
    logic [31:0] ex_target_pc;
    logic        las_hazard;

    logic        trap_enter;
    logic        mret_exec;
    logic        trap_squash;
    logic        trap_flush;
    logic        mret_flush;
    logic        trap_redirect_valid;
    logic [31:0] trap_redirect_pc;
    logic [31:0] trap_mepc;
    logic [31:0] trap_mcause;
    logic [31:0] trap_mtval;

    // =========================================================================
    // Stage 1: Instruction Fetch (IF) — Next-PC Addressing
    // =========================================================================
    logic        if_valid;
    logic [31:0] pc_reg;
    logic [31:0] next_pc;

    // Redirect priority: Reset -> MEM Trap/MRET -> EX Branch/Jump -> Stall -> PC+4
    always_comb begin
        if (!if_valid) begin
            next_pc = RESET_PC;
        end else if (trap_redirect_valid) begin
            next_pc = trap_redirect_pc;
        end else if (ex_redirect) begin
            next_pc = ex_target_pc;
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

    logic [1:0]  id_fwd_a;
    logic [1:0]  id_fwd_b;
    logic [31:0] ex_rs1_fwd;
    logic [31:0] ex_rs2_fwd;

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
    logic [4:0]  id_ex_rs1_addr;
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
    logic        id_ex_is_branch;
    logic [2:0]  id_ex_branch_op;
    logic        id_ex_is_jal;
    logic        id_ex_is_jalr;
    logic        id_ex_csr_en;
    logic [1:0]  id_ex_csr_op;
    logic        id_ex_csr_imm;
    logic        id_ex_is_ecall;
    logic        id_ex_is_ebreak;
    logic        id_ex_is_mret;
    logic        id_ex_is_illegal;
    (* max_fanout = 8 *) logic [1:0]  id_ex_fwd_a;
    (* max_fanout = 8 *) logic [1:0]  id_ex_fwd_b;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            id_ex_valid        <= 1'b0;
            id_ex_pc           <= 32'b0;
            id_ex_instr        <= 32'h0000_0013;
            id_ex_rs1_addr     <= 5'd0;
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
            id_ex_is_branch    <= 1'b0;
            id_ex_branch_op    <= 3'b000;
            id_ex_is_jal       <= 1'b0;
            id_ex_is_jalr      <= 1'b0;
            id_ex_csr_en       <= 1'b0;
            id_ex_csr_op       <= CSR_NONE;
            id_ex_csr_imm      <= 1'b0;
            id_ex_is_ecall     <= 1'b0;
            id_ex_is_ebreak    <= 1'b0;
            id_ex_is_mret      <= 1'b0;
            id_ex_is_illegal   <= 1'b0;
            id_ex_fwd_a        <= FWD_NONE;
            id_ex_fwd_b        <= FWD_NONE;
        end else if (flush_id_ex) begin
            id_ex_valid        <= 1'b0;
            id_ex_pc           <= 32'b0;
            id_ex_instr        <= 32'h0000_0013;
            id_ex_rs1_addr     <= 5'd0;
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
            id_ex_is_branch    <= 1'b0;
            id_ex_branch_op    <= 3'b000;
            id_ex_is_jal       <= 1'b0;
            id_ex_is_jalr      <= 1'b0;
            id_ex_csr_en       <= 1'b0;
            id_ex_csr_op       <= CSR_NONE;
            id_ex_csr_imm      <= 1'b0;
            id_ex_is_ecall     <= 1'b0;
            id_ex_is_ebreak    <= 1'b0;
            id_ex_is_mret      <= 1'b0;
            id_ex_is_illegal   <= 1'b0;
            id_ex_fwd_a        <= FWD_NONE;
            id_ex_fwd_b        <= FWD_NONE;
        end else if (stall_id_ex) begin
            // Capture any WB-forwarded operands before the retiring instruction leaves WB
            id_ex_rs1_data     <= ex_rs1_fwd;
            id_ex_rs2_data     <= ex_rs2_fwd;
            id_ex_fwd_a        <= FWD_NONE;
            id_ex_fwd_b        <= FWD_NONE;
        end else begin
            id_ex_valid        <= if_id_valid;
            id_ex_pc           <= if_id_pc;
            id_ex_instr        <= if_id_instr;
            id_ex_rs1_addr     <= id_rs1_addr;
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
            id_ex_is_branch    <= if_id_valid && id_is_branch;
            id_ex_branch_op    <= id_branch_op;
            id_ex_is_jal       <= if_id_valid && id_is_jal;
            id_ex_is_jalr      <= if_id_valid && id_is_jalr;
            id_ex_csr_en       <= if_id_valid && id_csr_en;
            id_ex_csr_op       <= id_csr_op;
            id_ex_csr_imm      <= id_csr_imm;
            id_ex_is_ecall     <= if_id_valid && id_is_ecall;
            id_ex_is_ebreak    <= if_id_valid && id_is_ebreak;
            id_ex_is_mret      <= if_id_valid && id_is_mret;
            id_ex_is_illegal   <= if_id_valid && id_is_illegal;
            id_ex_fwd_a        <= id_fwd_a;
            id_ex_fwd_b        <= id_fwd_b;
        end
    end

    // Forward declarations of EX/MEM, MEM/WB, and MEM CSR read needed in EX
    logic        ex_mem_valid;
    logic [31:0] ex_mem_pc;
    logic [31:0] ex_mem_instr;
    logic [4:0]  ex_mem_rd_addr;
    logic [31:0] ex_mem_alu_result;
    logic [31:0] ex_mem_store_data;
    logic        ex_mem_reg_wen;
    logic [1:0]  ex_mem_wb_sel;
    logic        ex_mem_mem_ren;
    logic        ex_mem_mem_wen;
    logic [1:0]  ex_mem_mem_size;
    logic        ex_mem_mem_unsigned;
    logic        ex_mem_csr_en;
    logic [1:0]  ex_mem_csr_op;
    logic [31:0] ex_mem_csr_wdata;
    logic        ex_mem_is_ecall;
    logic        ex_mem_is_ebreak;
    logic        ex_mem_is_mret;
    logic        ex_mem_is_illegal;
    logic        ex_mem_inst_misaligned;
    logic [31:0] ex_mem_target_pc;

    logic [31:0] mem_csr_rdata;

    /* verilator lint_off UNUSEDSIGNAL */
    // Consumed by tb_soc retirement monitor and RVFI
    logic        mem_wb_valid;
    logic [31:0] mem_wb_pc;
    logic [31:0] mem_wb_instr;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [4:0]  mem_wb_rd_addr;
    logic [31:0] mem_wb_data;
    logic        mem_wb_reg_wen;

    // =========================================================================
    // Stage 3: Execute (EX) — Forwarding, ALU, Branch Unit, Load Request
    // =========================================================================
    logic [1:0]  fwd_a;
    logic [1:0]  fwd_b;
    logic [31:0] ex_op_a;
    logic [31:0] ex_op_b;
    logic [31:0] ex_alu_result;
    logic [31:0] ex_pc_plus4;
    logic [31:0] ex_csr_wdata;
    logic        ex_target_misaligned;

    /* verilator lint_off UNUSEDSIGNAL */
    logic        ex_branch_taken;
    /* verilator lint_on UNUSEDSIGNAL */

    // Pre-compute forwarding selects in ID and register them into ID/EX.
    // id_ex_reg_wen and ex_mem_reg_wen are already gated by valid bits.
    forwarding_unit u_forwarding (
        .ex_rs1_addr_i (id_rs1_addr),
        .ex_rs2_addr_i (id_rs2_addr),
        .mem_reg_wen_i (id_ex_reg_wen),
        .mem_rd_addr_i (id_ex_rd_addr),
        .wb_reg_wen_i  (ex_mem_reg_wen),
        .wb_rd_addr_i  (ex_mem_rd_addr),
        .fwd_a_o       (id_fwd_a),
        .fwd_b_o       (id_fwd_b)
    );

    assign fwd_a = id_ex_fwd_a;
    assign fwd_b = id_ex_fwd_b;

    always_comb begin
        case (fwd_a)
            FWD_MEM: ex_rs1_fwd = ex_mem_alu_result;
            FWD_WB:  ex_rs1_fwd = mem_wb_data;
            default: ex_rs1_fwd = id_ex_rs1_data;
        endcase

        case (fwd_b)
            FWD_MEM: ex_rs2_fwd = ex_mem_alu_result;
            FWD_WB:  ex_rs2_fwd = mem_wb_data;
            default: ex_rs2_fwd = id_ex_rs2_data;
        endcase
    end

    always_comb begin
        case (id_ex_op_a_sel)
            OP_A_RS1:  ex_op_a = ex_rs1_fwd;
            OP_A_PC:   ex_op_a = id_ex_pc;
            OP_A_ZERO: ex_op_a = 32'b0;
            default:   ex_op_a = ex_rs1_fwd;
        endcase
    end

    // Immediate select happens AFTER forwarding, only for ALU operand B
    assign ex_op_b      = (id_ex_op_b_sel == OP_B_IMM) ? id_ex_imm : ex_rs2_fwd;
    assign ex_csr_wdata = id_ex_csr_imm ? {27'b0, id_ex_rs1_addr} : ex_rs1_fwd;

    alu u_alu (
        .op_a_i   (ex_op_a),
        .op_b_i   (ex_op_b),
        .alu_op_i (id_ex_alu_op),
        .result_o (ex_alu_result)
    );

    branch_unit u_branch (
        .valid_i        (id_ex_valid),
        .pc_i           (id_ex_pc),
        .rs1_data_i     (ex_rs1_fwd),
        .rs2_data_i     (ex_rs2_fwd),
        .imm_i          (id_ex_imm),
        .is_branch_i    (id_ex_is_branch),
        .branch_op_i    (id_ex_branch_op),
        .is_jal_i       (id_ex_is_jal),
        .is_jalr_i      (id_ex_is_jalr),
        .branch_taken_o (ex_branch_taken),
        .redirect_o     (ex_redirect),
        .target_pc_o    (ex_target_pc),
        .pc_plus4_o     (ex_pc_plus4),
        .misaligned_o   (ex_target_misaligned)
    );

    // Dedicated fast load/store address adder (rs1 + imm) off the full ALU path
    logic [31:0] ex_mem_addr;
    assign ex_mem_addr = ex_rs1_fwd + id_ex_imm;

    // Registered-side MMIO store check (off the EX carry chain):
    // Any load immediately following a store to CLINT/UART/GPIO stalls 1 cycle
    // so side-effecting peripheral writes commit before the next read.
    logic mem_is_mmio;
    assign mem_is_mmio = (ex_mem_alu_result[31:16] == 16'h0200) ||
                         (ex_mem_alu_result[31:16] == 16'h2000) ||
                         (ex_mem_alu_result[31:16] == 16'h2001);

    // Conservative low-bit word match (bits [7:2]) + registered MMIO store stall:
    // Breaks the 32-bit carry + 30-bit compare chain feeding stall_pc -> imem_addr_o.
    assign las_hazard = id_ex_valid && id_ex_mem_ren &&
                        ex_mem_valid && ex_mem_mem_wen &&
                        (mem_is_mmio || (ex_mem_addr[7:2] == ex_mem_alu_result[7:2]));

    hazard_unit u_hazard (
        .id_valid_i     (if_id_valid),
        .id_rs1_addr_i  (id_rs1_addr),
        .id_rs2_addr_i  (id_rs2_addr),
        .id_uses_rs1_i  (id_uses_rs1),
        .id_uses_rs2_i  (id_uses_rs2),
        .ex_valid_i     (id_ex_valid),
        .ex_mem_ren_i   (id_ex_mem_ren || id_ex_csr_en),
        .ex_rd_addr_i   (id_ex_rd_addr),
        .trap_flush_i   (trap_flush),
        .mret_flush_i   (mret_flush),
        .ex_redirect_i  (ex_redirect),
        .las_hazard_i   (las_hazard),
        .stall_pc_o     (stall_pc),
        .stall_if_id_o  (stall_if_id),
        .stall_id_ex_o  (stall_id_ex),
        .flush_if_id_o  (flush_if_id),
        .flush_id_ex_o  (flush_id_ex),
        .flush_ex_mem_o (flush_ex_mem)
    );

    // Suppress speculative read if EX is being stalled (LAS) or flushed (trap/MRET)
    assign dmem_ren_o   = id_ex_valid && id_ex_mem_ren &&
                          !las_hazard && !trap_flush && !mret_flush;
    assign dmem_raddr_o = ex_mem_addr;

    // Fold JAL/JALR link address (PC+4) before EX/MEM so MEM->EX forwarding
    // reads ex_mem_alu_result directly with zero combinational mux delay.
    logic [31:0] ex_result_val;
    assign ex_result_val = (id_ex_wb_sel == WB_PC4) ? ex_pc_plus4 : ex_alu_result;

    // =========================================================================
    // EX/MEM Pipeline Register
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_mem_valid           <= 1'b0;
            ex_mem_pc              <= 32'b0;
            ex_mem_instr           <= 32'h0000_0013;
            ex_mem_rd_addr         <= 5'd0;
            ex_mem_alu_result      <= 32'b0;
            ex_mem_store_data      <= 32'b0;
            ex_mem_reg_wen         <= 1'b0;
            ex_mem_wb_sel          <= WB_ALU;
            ex_mem_mem_ren         <= 1'b0;
            ex_mem_mem_wen         <= 1'b0;
            ex_mem_mem_size        <= MEM_WORD;
            ex_mem_mem_unsigned    <= 1'b0;
            ex_mem_csr_en          <= 1'b0;
            ex_mem_csr_op          <= CSR_NONE;
            ex_mem_csr_wdata       <= 32'b0;
            ex_mem_is_ecall        <= 1'b0;
            ex_mem_is_ebreak       <= 1'b0;
            ex_mem_is_mret         <= 1'b0;
            ex_mem_is_illegal      <= 1'b0;
            ex_mem_inst_misaligned <= 1'b0;
            ex_mem_target_pc       <= 32'b0;
        end else if (flush_ex_mem) begin
            ex_mem_valid           <= 1'b0;
            ex_mem_pc              <= 32'b0;
            ex_mem_instr           <= 32'h0000_0013;
            ex_mem_rd_addr         <= 5'd0;
            ex_mem_alu_result      <= 32'b0;
            ex_mem_store_data      <= 32'b0;
            ex_mem_reg_wen         <= 1'b0;
            ex_mem_wb_sel          <= WB_ALU;
            ex_mem_mem_ren         <= 1'b0;
            ex_mem_mem_wen         <= 1'b0;
            ex_mem_mem_size        <= MEM_WORD;
            ex_mem_mem_unsigned    <= 1'b0;
            ex_mem_csr_en          <= 1'b0;
            ex_mem_csr_op          <= CSR_NONE;
            ex_mem_csr_wdata       <= 32'b0;
            ex_mem_is_ecall        <= 1'b0;
            ex_mem_is_ebreak       <= 1'b0;
            ex_mem_is_mret         <= 1'b0;
            ex_mem_is_illegal      <= 1'b0;
            ex_mem_inst_misaligned <= 1'b0;
            ex_mem_target_pc       <= 32'b0;
        end else begin
            ex_mem_valid           <= id_ex_valid;
            ex_mem_pc              <= id_ex_pc;
            ex_mem_instr           <= id_ex_instr;
            ex_mem_rd_addr         <= id_ex_rd_addr;
            ex_mem_alu_result      <= ex_result_val;
            ex_mem_store_data      <= ex_rs2_fwd;
            ex_mem_reg_wen         <= id_ex_valid && id_ex_reg_wen;
            ex_mem_wb_sel          <= id_ex_wb_sel;
            ex_mem_mem_ren         <= id_ex_valid && id_ex_mem_ren;
            ex_mem_mem_wen         <= id_ex_valid && id_ex_mem_wen;
            ex_mem_mem_size        <= id_ex_mem_size;
            ex_mem_mem_unsigned    <= id_ex_mem_unsigned;
            ex_mem_csr_en          <= id_ex_valid && id_ex_csr_en;
            ex_mem_csr_op          <= id_ex_csr_op;
            ex_mem_csr_wdata       <= ex_csr_wdata;
            ex_mem_is_ecall        <= id_ex_valid && id_ex_is_ecall;
            ex_mem_is_ebreak       <= id_ex_valid && id_ex_is_ebreak;
            ex_mem_is_mret         <= id_ex_valid && id_ex_is_mret;
            ex_mem_is_illegal      <= id_ex_valid && id_ex_is_illegal;
            ex_mem_inst_misaligned <= id_ex_valid && ex_target_misaligned;
            ex_mem_target_pc       <= ex_target_pc;
        end
    end

`ifdef FORMAL
    logic [31:0] ex_mem_rs1_rdata_f;
    logic [31:0] ex_mem_rs2_rdata_f;
    logic        ex_mem_redirect_f;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_mem_rs1_rdata_f <= 32'b0;
            ex_mem_rs2_rdata_f <= 32'b0;
            ex_mem_redirect_f  <= 1'b0;
        end else if (flush_ex_mem) begin
            ex_mem_rs1_rdata_f <= 32'b0;
            ex_mem_rs2_rdata_f <= 32'b0;
            ex_mem_redirect_f  <= 1'b0;
        end else begin
            ex_mem_rs1_rdata_f <= ex_rs1_fwd;
            ex_mem_rs2_rdata_f <= ex_rs2_fwd;
            ex_mem_redirect_f  <= id_ex_valid && ex_redirect;
        end
    end
`endif

    // =========================================================================
    // Stage 4: Memory / Commit (MEM) — LSU, CSR File, Trap Controller
    // =========================================================================
    logic [31:0] mem_load_data;
    logic [31:0] mem_wb_data_next;
    logic        mem_load_misaligned;
    logic        mem_store_misaligned;
    logic        mem_csr_illegal;

    logic        csr_mstatus_mie;
    logic        csr_mie_mtie;
    logic        csr_mip_mtip;
    logic [31:0] csr_mtvec;
    logic [31:0] csr_mepc;

    lsu u_lsu (
        .valid_i            (ex_mem_valid),
        .mem_ren_i          (ex_mem_mem_ren),
        .mem_wen_i          (ex_mem_mem_wen),
        .mem_size_i         (ex_mem_mem_size),
        .mem_unsigned_i     (ex_mem_mem_unsigned),
        .trap_squash_i      (trap_squash),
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

    csr_file u_csr_file (
        .clk               (clk),
        .rst_n             (rst_n),
        .valid_i           (ex_mem_valid),
        .csr_en_i          (ex_mem_csr_en),
        .csr_op_i          (ex_mem_csr_op),
        .csr_addr_i        (ex_mem_instr[31:20]),
        .csr_rs1_or_uimm_i (ex_mem_instr[19:15]),
        .csr_wdata_i       (ex_mem_csr_wdata),
        .trap_squash_i     (trap_squash),
        .csr_rdata_o       (mem_csr_rdata),
        .csr_illegal_o     (mem_csr_illegal),
        .timer_irq_i       (timer_irq_i),
        .instret_inc_i     (ex_mem_valid && !trap_squash),
        .trap_enter_i      (trap_enter),
        .trap_mepc_i       (trap_mepc),
        .trap_mcause_i     (trap_mcause),
        .trap_mtval_i      (trap_mtval),
        .mret_exec_i       (mret_exec),
        .mstatus_mie_o     (csr_mstatus_mie),
        .mie_mtie_o        (csr_mie_mtie),
        .mip_mtip_o        (csr_mip_mtip),
        .mtvec_o           (csr_mtvec),
        .mepc_o            (csr_mepc)
    );

    trap_controller u_trap_ctrl (
        .mstatus_mie_i          (csr_mstatus_mie),
        .mie_mtie_i             (csr_mie_mtie),
        .mip_mtip_i             (csr_mip_mtip),
        .mtvec_i                (csr_mtvec),
        .mepc_i                 (csr_mepc),
        .mem_valid_i            (ex_mem_valid),
        .mem_illegal_i          (ex_mem_is_illegal),
        .mem_csr_illegal_i      (mem_csr_illegal),
        .mem_ecall_i            (ex_mem_is_ecall),
        .mem_ebreak_i           (ex_mem_is_ebreak),
        .mem_inst_misaligned_i  (ex_mem_inst_misaligned),
        .mem_load_misaligned_i  (mem_load_misaligned),
        .mem_store_misaligned_i (mem_store_misaligned),
        .mem_mret_i             (ex_mem_is_mret),
        .mem_instr_i            (ex_mem_instr),
        .mem_alu_result_i       (ex_mem_alu_result),
        .mem_target_pc_i        (ex_mem_target_pc),
        .mem_pc_i               (ex_mem_pc),
        .ex_valid_i             (id_ex_valid),
        .ex_pc_i                (id_ex_pc),
        .id_valid_i             (if_id_valid),
        .id_pc_i                (if_id_pc),
        .if_valid_i             (if_valid),
        .if_pc_i                (pc_reg),
        .pc_fallback_i          (pc_reg),
        .trap_enter_o           (trap_enter),
        .mret_exec_o            (mret_exec),
        .trap_squash_o          (trap_squash),
        .trap_flush_o           (trap_flush),
        .mret_flush_o           (mret_flush),
        .redirect_valid_o       (trap_redirect_valid),
        .redirect_pc_o          (trap_redirect_pc),
        .trap_mepc_o            (trap_mepc),
        .trap_mcause_o          (trap_mcause),
        .trap_mtval_o           (trap_mtval)
    );

    always_comb begin
        case (ex_mem_wb_sel)
            WB_MEM:  mem_wb_data_next = mem_load_data;
            WB_CSR:  mem_wb_data_next = mem_csr_rdata;
            default: mem_wb_data_next = ex_mem_alu_result; // WB_ALU and WB_PC4
        endcase
    end

    // =========================================================================
    // MEM/WB Pipeline Register & Stage 5: Write-Back (WB)
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_wb_valid   <= 1'b0;
            mem_wb_pc      <= 32'b0;
            mem_wb_instr   <= 32'h0000_0013;
            mem_wb_rd_addr <= 5'd0;
            mem_wb_data    <= 32'b0;
            mem_wb_reg_wen <= 1'b0;
        end else begin
            mem_wb_valid   <= ex_mem_valid && !trap_squash;
            mem_wb_pc      <= ex_mem_pc;
            mem_wb_instr   <= ex_mem_instr;
            mem_wb_rd_addr <= ex_mem_rd_addr;
            mem_wb_data    <= mem_wb_data_next;
            mem_wb_reg_wen <= ex_mem_valid && ex_mem_reg_wen && !trap_squash;
        end
    end

    assign wb_reg_wen = mem_wb_reg_wen;
    assign wb_rd_addr = mem_wb_rd_addr;
    assign wb_rd_data = mem_wb_data;

`ifdef FORMAL
    logic [31:0] mem_pc_wdata_f;
    assign mem_pc_wdata_f = mret_exec         ? csr_mepc :
                            ex_mem_redirect_f ? ex_mem_target_pc :
                                                (ex_mem_pc + 32'd4);

    logic [31:0] mem_wb_pc_wdata_f;
    logic [31:0] mem_wb_rs1_rdata_f;
    logic [31:0] mem_wb_rs2_rdata_f;
    logic [31:0] mem_wb_mem_addr_f;
    logic [31:0] mem_wb_mem_rdata_f;
    logic [31:0] mem_wb_mem_wdata_f;
    logic [3:0]  mem_wb_mem_wstrb_f;
    logic        mem_wb_trap_f;
    logic [31:0] mem_wb_trap_pc_f;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_wb_pc_wdata_f  <= 32'b0;
            mem_wb_rs1_rdata_f <= 32'b0;
            mem_wb_rs2_rdata_f <= 32'b0;
            mem_wb_mem_addr_f  <= 32'b0;
            mem_wb_mem_rdata_f <= 32'b0;
            mem_wb_mem_wdata_f <= 32'b0;
            mem_wb_mem_wstrb_f <= 4'b0;
            mem_wb_trap_f      <= 1'b0;
            mem_wb_trap_pc_f   <= 32'b0;
        end else begin
            mem_wb_pc_wdata_f  <= mem_pc_wdata_f;
            mem_wb_rs1_rdata_f <= ex_mem_rs1_rdata_f;
            mem_wb_rs2_rdata_f <= ex_mem_rs2_rdata_f;
            mem_wb_mem_addr_f  <= ex_mem_alu_result;
            mem_wb_mem_rdata_f <= dmem_rdata_i;
            mem_wb_mem_wdata_f <= dmem_wdata_o;
            mem_wb_mem_wstrb_f <= dmem_wen_o ? dmem_wstrb_o : 4'b0;
            mem_wb_trap_f      <= trap_enter;
            mem_wb_trap_pc_f   <= trap_redirect_pc;
        end
    end

    assign rvfi_valid_o     = mem_wb_valid;
    assign rvfi_instr_o     = mem_wb_instr;
    assign rvfi_pc_rdata_o  = mem_wb_pc;
    assign rvfi_pc_wdata_o  = mem_wb_pc_wdata_f;
    assign rvfi_rs1_rdata_o = mem_wb_rs1_rdata_f;
    assign rvfi_rs2_rdata_o = mem_wb_rs2_rdata_f;
    assign rvfi_rd_addr_o   = mem_wb_reg_wen ? mem_wb_rd_addr : 5'd0;
    assign rvfi_rd_wdata_o  = (mem_wb_reg_wen && (mem_wb_rd_addr != 5'd0)) ? mem_wb_data : 32'b0;
    assign rvfi_mem_addr_o  = mem_wb_mem_addr_f;
    assign rvfi_mem_rdata_o = mem_wb_mem_rdata_f;
    assign rvfi_mem_wdata_o = mem_wb_mem_wdata_f;
    assign rvfi_mem_wstrb_o = mem_wb_mem_wstrb_f;
    assign rvfi_trap_o      = mem_wb_trap_f;
    assign rvfi_trap_pc_o   = mem_wb_trap_pc_f;
`endif
endmodule
