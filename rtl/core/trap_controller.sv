module trap_controller (
    // Interrupt enable and pending state (from csr_file)
    input  logic        mstatus_mie_i,
    input  logic        mie_mtie_i,
    input  logic        mip_mtip_i,

    // Trap vector & return PC (from csr_file; low 2 bits forced to 0)
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] mtvec_i,
    input  logic [31:0] mepc_i,
    /* verilator lint_on UNUSEDSIGNAL */

    // MEM-stage exception & MRET flags
    input  logic        mem_valid_i,
    input  logic        mem_illegal_i,
    input  logic        mem_csr_illegal_i,
    input  logic        mem_ecall_i,
    input  logic        mem_ebreak_i,
    input  logic        mem_inst_misaligned_i,
    input  logic        mem_load_misaligned_i,
    input  logic        mem_store_misaligned_i,
    input  logic        mem_mret_i,

    // Faulting context in MEM (for mtval)
    input  logic [31:0] mem_instr_i,
    input  logic [31:0] mem_alu_result_i,
    input  logic [31:0] mem_target_pc_i,

    // Pipeline stage valid bits & PCs (for oldest-valid mepc selection)
    input  logic [31:0] mem_pc_i,
    input  logic        ex_valid_i,
    input  logic [31:0] ex_pc_i,
    input  logic        id_valid_i,
    input  logic [31:0] id_pc_i,
    input  logic        if_valid_i,
    input  logic [31:0] if_pc_i,
    input  logic [31:0] pc_fallback_i,

    // Outputs to csr_file, pipeline registers, hazard_unit, and IF PC mux
    output logic        trap_enter_o,
    output logic        mret_exec_o,
    output logic        trap_squash_o,
    output logic        trap_flush_o,
    output logic        mret_flush_o,
    output logic        redirect_valid_o,
    output logic [31:0] redirect_pc_o,
    output logic [31:0] trap_mepc_o,
    output logic [31:0] trap_mcause_o,
    output logic [31:0] trap_mtval_o
);
    `include "riscv_defs.svh"

    logic mem_any_illegal;
    logic mem_has_exc;
    logic mem_is_mret;
    logic irq_enabled;
    logic irq_take;

    assign mem_any_illegal = mem_illegal_i || mem_csr_illegal_i;

    assign mem_has_exc = mem_valid_i && (
        mem_any_illegal ||
        mem_ecall_i ||
        mem_ebreak_i ||
        mem_inst_misaligned_i ||
        mem_load_misaligned_i ||
        mem_store_misaligned_i
    );

    // MRET is only valid when MEM holds a valid, non-faulting MRET instruction
    assign mem_is_mret = mem_valid_i && mem_mret_i && !mem_has_exc;

    // Defer timer interrupt if MEM is itself taking an exception or executing MRET
    assign irq_enabled = mstatus_mie_i && mie_mtie_i && mip_mtip_i;
    assign irq_take    = irq_enabled && !mem_has_exc && !mem_is_mret;

    // Primary control outputs
    assign trap_enter_o     = mem_has_exc || irq_take;
    assign mret_exec_o      = mem_is_mret;
    assign trap_squash_o    = trap_enter_o;
    assign trap_flush_o     = trap_enter_o;
    assign mret_flush_o     = mret_exec_o;
    assign redirect_valid_o = trap_enter_o || mret_exec_o;
    assign redirect_pc_o    = trap_enter_o ? {mtvec_i[31:2], 2'b00}
                                           : {mepc_i[31:2],  2'b00};

    // Oldest-valid PC selection for mepc (MEM -> EX -> ID -> IF -> fallback)
    always_comb begin
        if (mem_valid_i) begin
            trap_mepc_o = mem_pc_i;
        end else if (ex_valid_i) begin
            trap_mepc_o = ex_pc_i;
        end else if (id_valid_i) begin
            trap_mepc_o = id_pc_i;
        end else if (if_valid_i) begin
            trap_mepc_o = if_pc_i;
        end else begin
            trap_mepc_o = pc_fallback_i;
        end
    end

    // mcause and mtval selection (synchronous exceptions take priority over deferred IRQ)
    always_comb begin
        trap_mcause_o = 32'b0;
        trap_mtval_o  = 32'b0;

        if (mem_has_exc) begin
            if (mem_any_illegal) begin
                trap_mcause_o = CAUSE_ILLEGAL_INSTR;
                trap_mtval_o  = mem_instr_i;
            end else if (mem_ebreak_i) begin
                trap_mcause_o = CAUSE_BREAKPOINT;
                trap_mtval_o  = 32'b0;
            end else if (mem_ecall_i) begin
                trap_mcause_o = CAUSE_ECALL_M;
                trap_mtval_o  = 32'b0;
            end else if (mem_inst_misaligned_i) begin
                trap_mcause_o = CAUSE_INST_MISALIGNED;
                trap_mtval_o  = mem_target_pc_i;
            end else if (mem_load_misaligned_i) begin
                trap_mcause_o = CAUSE_LOAD_MISALIGNED;
                trap_mtval_o  = mem_alu_result_i;
            end else if (mem_store_misaligned_i) begin
                trap_mcause_o = CAUSE_STORE_MISALIGNED;
                trap_mtval_o  = mem_alu_result_i;
            end
        end else if (irq_take) begin
            trap_mcause_o = CAUSE_IRQ_MTIMER;
            trap_mtval_o  = 32'b0;
        end
    end
endmodule
