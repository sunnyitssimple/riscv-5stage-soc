module csr_file (
    input  logic        clk,
    input  logic        rst_n,

    // MEM-stage CSR instruction interface
    input  logic        valid_i,
    input  logic        csr_en_i,
    input  logic [1:0]  csr_op_i,
    input  logic [11:0] csr_addr_i,
    input  logic [4:0]  csr_rs1_or_uimm_i, // instr[19:15]: determines write for RS/RC
    input  logic [31:0] csr_wdata_i,       // Forwarded rs1 or zero-extended 5-bit uimm
    input  logic        trap_squash_i,

    output logic [31:0] csr_rdata_o,
    output logic        csr_illegal_o,

    // External interrupt and retirement counter inputs
    input  logic        timer_irq_i,       // From CLINT (mtime >= mtimecmp)
    input  logic        instret_inc_i,     // High when valid instruction retires in WB

    // Hardware trap entry & MRET control (from trap_controller in MEM)
    input  logic        trap_enter_i,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] trap_mepc_i,       // Bits [1:0] hardwired to 0 (IALIGN=32)
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [31:0] trap_mcause_i,
    input  logic [31:0] trap_mtval_i,
    input  logic        mret_exec_i,

    // Direct state outputs for trap_controller and PC redirect
    output logic        mstatus_mie_o,
    output logic        mie_mtie_o,
    output logic        mip_mtip_o,
    output logic [31:0] mtvec_o,
    output logic [31:0] mepc_o
);
    `include "riscv_defs.svh"

    // =========================================================================
    // CSR Registers
    // =========================================================================
    logic        mstatus_mie_q;
    logic        mstatus_mpie_q;
    logic        mie_mtie_q;
    logic [29:0] mtvec_base_q;
    logic [31:0] mscratch_q;
    logic [29:0] mepc_q;
    logic [31:0] mcause_q;
    logic [31:0] mtval_q;
    logic [63:0] mcycle_q;
    logic [63:0] minstret_q;

    // Formatted architectural views
    logic [31:0] mstatus_val;
    logic [31:0] mie_val;
    logic [31:0] mtvec_val;
    logic [31:0] mepc_val;
    logic [31:0] mip_val;

    // MPP [12:11] hardwired to 2'b11 (M-mode only)
    assign mstatus_val = {19'b0, 2'b11, 3'b0, mstatus_mpie_q, 3'b0, mstatus_mie_q, 3'b0};
    assign mie_val     = {24'b0, mie_mtie_q, 7'b0};
    assign mtvec_val   = {mtvec_base_q, 2'b00};
    assign mepc_val    = {mepc_q, 2'b00};
    assign mip_val     = {24'b0, timer_irq_i, 7'b0};

    assign mstatus_mie_o = mstatus_mie_q;
    assign mie_mtie_o    = mie_mtie_q;
    assign mip_mtip_o    = timer_irq_i;
    assign mtvec_o       = mtvec_val;
    assign mepc_o        = mepc_val;

    // =========================================================================
    // Address Decode, Read Mux & Illegal Access Detection
    // =========================================================================
    logic csr_addr_valid;
    logic csr_is_ro;
    logic csr_do_write;
    logic csr_wr_en;

    always_comb begin
        csr_addr_valid = 1'b1;
        csr_rdata_o    = 32'b0;

        case (csr_addr_i)
            CSR_MSTATUS:   csr_rdata_o = mstatus_val;
            CSR_MISA:      csr_rdata_o = 32'h4000_0100; // RV32I
            CSR_MIE:       csr_rdata_o = mie_val;
            CSR_MTVEC:     csr_rdata_o = mtvec_val;
            CSR_MSCRATCH:  csr_rdata_o = mscratch_q;
            CSR_MEPC:      csr_rdata_o = mepc_val;
            CSR_MCAUSE:    csr_rdata_o = mcause_q;
            CSR_MTVAL:     csr_rdata_o = mtval_q;
            CSR_MIP:       csr_rdata_o = mip_val;
            CSR_MCYCLE:    csr_rdata_o = mcycle_q[31:0];
            CSR_MCYCLEH:   csr_rdata_o = mcycle_q[63:32];
            CSR_MINSTRET:  csr_rdata_o = minstret_q[31:0];
            CSR_MINSTRETH: csr_rdata_o = minstret_q[63:32];
            CSR_MVENDORID,
            CSR_MARCHID,
            CSR_MIMPID,
            CSR_MHARTID:   csr_rdata_o = 32'h0000_0000;
            default: begin
                csr_addr_valid = 1'b0;
                csr_rdata_o    = 32'b0;
            end
        endcase
    end

    // CSRs at 0xC00..0xFFF (top two bits == 2'b11) are strictly read-only
    assign csr_is_ro = (csr_addr_i[11:10] == 2'b11);

    // CSRRW always writes; CSRRS/CSRRC write only if rs1/uimm != 0
    assign csr_do_write = (csr_op_i == CSR_RW) ||
                          (((csr_op_i == CSR_RS) || (csr_op_i == CSR_RC)) &&
                           (csr_rs1_or_uimm_i != 5'd0));

    assign csr_illegal_o = valid_i && csr_en_i &&
                           (!csr_addr_valid || (csr_do_write && csr_is_ro));

    assign csr_wr_en = valid_i && csr_en_i && csr_do_write &&
                       !csr_illegal_o && !trap_squash_i;

    // Atomic Read-Modify-Write next value
    logic [31:0] csr_wval;
    always_comb begin
        case (csr_op_i)
            CSR_RW:  csr_wval = csr_wdata_i;
            CSR_RS:  csr_wval = csr_rdata_o | csr_wdata_i;
            CSR_RC:  csr_wval = csr_rdata_o & ~csr_wdata_i;
            default: csr_wval = csr_rdata_o;
        endcase
    end

    // =========================================================================
    // Synchronous State Updates
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mstatus_mie_q  <= 1'b0;
            mstatus_mpie_q <= 1'b0;
            mie_mtie_q     <= 1'b0;
            mtvec_base_q   <= 30'b0;
            mscratch_q     <= 32'b0;
            mepc_q         <= 30'b0;
            mcause_q       <= 32'b0;
            mtval_q        <= 32'b0;
            mcycle_q       <= 64'b0;
            minstret_q     <= 64'b0;
        end else begin
            // 1. Hardware trap entry & MRET take priority over software writes
            if (trap_enter_i) begin
                mstatus_mpie_q <= mstatus_mie_q;
                mstatus_mie_q  <= 1'b0;
                mepc_q         <= trap_mepc_i[31:2];
                mcause_q       <= trap_mcause_i;
                mtval_q        <= trap_mtval_i;
            end else if (mret_exec_i) begin
                mstatus_mie_q  <= mstatus_mpie_q;
                mstatus_mpie_q <= 1'b1;
            end else if (csr_wr_en) begin
                case (csr_addr_i)
                    CSR_MSTATUS: begin
                        mstatus_mie_q  <= csr_wval[3];
                        mstatus_mpie_q <= csr_wval[7];
                    end
                    CSR_MIE:      mie_mtie_q   <= csr_wval[7];
                    CSR_MTVEC:    mtvec_base_q <= csr_wval[31:2];
                    CSR_MSCRATCH: mscratch_q   <= csr_wval;
                    CSR_MEPC:     mepc_q       <= csr_wval[31:2];
                    CSR_MCAUSE:   mcause_q     <= csr_wval;
                    CSR_MTVAL:    mtval_q      <= csr_wval;
                    // MISA and MIP writes are ignored without trapping
                    default: ;
                endcase
            end

            // 2. 64-bit mcycle counter: software write wins over same-cycle increment
            if (csr_wr_en && (csr_addr_i == CSR_MCYCLE)) begin
                mcycle_q[31:0] <= csr_wval;
            end else if (csr_wr_en && (csr_addr_i == CSR_MCYCLEH)) begin
                mcycle_q[63:32] <= csr_wval;
            end else begin
                mcycle_q <= mcycle_q + 64'd1;
            end

            // 3. 64-bit minstret counter: software write wins over same-cycle increment
            if (csr_wr_en && (csr_addr_i == CSR_MINSTRET)) begin
                minstret_q[31:0] <= csr_wval;
            end else if (csr_wr_en && (csr_addr_i == CSR_MINSTRETH)) begin
                minstret_q[63:32] <= csr_wval;
            end else if (instret_inc_i) begin
                minstret_q <= minstret_q + 64'd1;
            end
        end
    end
endmodule
