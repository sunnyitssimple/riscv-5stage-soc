module branch_unit (
    input  logic        valid_i,
    input  logic [31:0] pc_i,
    input  logic [31:0] rs1_data_i,
    input  logic [31:0] rs2_data_i,
    input  logic [31:0] imm_i,
    input  logic        is_branch_i,
    input  logic [2:0]  branch_op_i,
    input  logic        is_jal_i,
    input  logic        is_jalr_i,

    output logic        branch_taken_o,
    output logic        redirect_o,
    output logic [31:0] target_pc_o,
    output logic [31:0] pc_plus4_o,
    output logic        misaligned_o
);
    localparam logic [2:0] BR_BEQ  = 3'b000;
    localparam logic [2:0] BR_BNE  = 3'b001;
    localparam logic [2:0] BR_BLT  = 3'b100;
    localparam logic [2:0] BR_BGE  = 3'b101;
    localparam logic [2:0] BR_BLTU = 3'b110;
    localparam logic [2:0] BR_BGEU = 3'b111;

    logic [31:0] pc_target;
    logic [31:0] jalr_target;
    logic        raw_redirect;

    always_comb begin
        case (branch_op_i)
            BR_BEQ:  branch_taken_o = (rs1_data_i == rs2_data_i);
            BR_BNE:  branch_taken_o = (rs1_data_i != rs2_data_i);
            BR_BLT:  branch_taken_o = ($signed(rs1_data_i) <  $signed(rs2_data_i));
            BR_BGE:  branch_taken_o = ($signed(rs1_data_i) >= $signed(rs2_data_i));
            BR_BLTU: branch_taken_o = (rs1_data_i <  rs2_data_i);
            BR_BGEU: branch_taken_o = (rs1_data_i >= rs2_data_i);
            default: branch_taken_o = 1'b0;
        endcase
    end

    assign pc_plus4_o   = pc_i + 32'd4;
    assign pc_target    = pc_i + imm_i;
    assign jalr_target  = (rs1_data_i + imm_i) & 32'hFFFF_FFFE;
    assign target_pc_o  = is_jalr_i ? jalr_target : pc_target;

    assign raw_redirect = valid_i && (is_jal_i || is_jalr_i || (is_branch_i && branch_taken_o));
    assign misaligned_o = raw_redirect && (target_pc_o[1:0] != 2'b00);
    assign redirect_o   = raw_redirect && !misaligned_o;
endmodule
