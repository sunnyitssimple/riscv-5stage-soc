module alu (
    input  logic [31:0] op_a_i,
    input  logic [31:0] op_b_i,
    input  logic [3:0]  alu_op_i,
    output logic [31:0] result_o
);
    `include "riscv_defs.svh"

    logic [4:0] shamt;
    assign shamt = op_b_i[4:0];

    always_comb begin
        case (alu_op_i)
            ALU_ADD:    result_o = op_a_i + op_b_i;
            ALU_SUB:    result_o = op_a_i - op_b_i;
            ALU_AND:    result_o = op_a_i & op_b_i;
            ALU_OR:     result_o = op_a_i | op_b_i;
            ALU_XOR:    result_o = op_a_i ^ op_b_i;
            ALU_SLL:    result_o = op_a_i << shamt;
            ALU_SRL:    result_o = op_a_i >> shamt;
            ALU_SRA:    result_o = $unsigned($signed(op_a_i) >>> shamt);
            ALU_SLT:    result_o = {31'b0, ($signed(op_a_i) < $signed(op_b_i))};
            ALU_SLTU:   result_o = {31'b0, (op_a_i < op_b_i)};
            ALU_PASS_B: result_o = op_b_i;
            default:    result_o = 32'b0;
        endcase
    end
endmodule
