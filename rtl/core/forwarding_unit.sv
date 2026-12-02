module forwarding_unit (
    input  logic [4:0] ex_rs1_addr_i,
    input  logic [4:0] ex_rs2_addr_i,

    input  logic       mem_reg_wen_i,
    input  logic [4:0] mem_rd_addr_i,

    input  logic       wb_reg_wen_i,
    input  logic [4:0] wb_rd_addr_i,

    output logic [1:0] fwd_a_o,
    output logic [1:0] fwd_b_o
);
    `include "riscv_defs.svh"

    always_comb begin
        // Operand A (rs1) forwarding: EX/MEM has priority over MEM/WB; never forward x0
        if (mem_reg_wen_i && (mem_rd_addr_i != 5'd0) && (mem_rd_addr_i == ex_rs1_addr_i)) begin
            fwd_a_o = FWD_MEM;
        end else if (wb_reg_wen_i && (wb_rd_addr_i != 5'd0) && (wb_rd_addr_i == ex_rs1_addr_i)) begin
            fwd_a_o = FWD_WB;
        end else begin
            fwd_a_o = FWD_NONE;
        end

        // Operand B (rs2) forwarding: EX/MEM has priority over MEM/WB; never forward x0
        if (mem_reg_wen_i && (mem_rd_addr_i != 5'd0) && (mem_rd_addr_i == ex_rs2_addr_i)) begin
            fwd_b_o = FWD_MEM;
        end else if (wb_reg_wen_i && (wb_rd_addr_i != 5'd0) && (wb_rd_addr_i == ex_rs2_addr_i)) begin
            fwd_b_o = FWD_WB;
        end else begin
            fwd_b_o = FWD_NONE;
        end
    end
endmodule
