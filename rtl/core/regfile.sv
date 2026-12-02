module regfile (
    input  logic        clk,
    input  logic        rst_n,

    input  logic [4:0]  rs1_addr_i,
    output logic [31:0] rs1_data_o,

    input  logic [4:0]  rs2_addr_i,
    output logic [31:0] rs2_data_o,

    input  logic        wen_i,
    input  logic [4:0]  waddr_i,
    input  logic [31:0] wdata_i
);
    logic [31:0] regs [0:31];
    integer i;

    // Synchronous write on rising clock edge; x0 is never written
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 32; i = i + 1) begin
                regs[i] <= 32'b0;
            end
        end else if (wen_i && (waddr_i != 5'd0)) begin
            regs[waddr_i] <= wdata_i;
        end
    end

    // Combinational reads with x0 hardwired to 0 and WB-to-ID bypass
    assign rs1_data_o = (rs1_addr_i == 5'd0)               ? 32'b0   :
                        (wen_i && (waddr_i == rs1_addr_i)) ? wdata_i :
                                                             regs[rs1_addr_i];

    assign rs2_data_o = (rs2_addr_i == 5'd0)               ? 32'b0   :
                        (wen_i && (waddr_i == rs2_addr_i)) ? wdata_i :
                                                             regs[rs2_addr_i];
endmodule
