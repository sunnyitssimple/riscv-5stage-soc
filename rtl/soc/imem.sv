module imem #(
    parameter int    DEPTH     = 8192, // 8192 x 32-bit = 32 KB
    parameter string INIT_FILE = ""
) (
    input  logic        clk,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] addr_i,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0] rdata_o
);
    localparam int ADDR_W = $clog2(DEPTH);

    logic [31:0]       mem [0:DEPTH-1];
    logic [ADDR_W-1:0] word_addr;

    assign word_addr = addr_i[ADDR_W+1:2];

    integer i;
    initial begin
        for (i = 0; i < DEPTH; i = i + 1) begin
            mem[i] = 32'h0000_0013; // NOP (addi x0, x0, 0)
        end
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end
    end

    // 1-cycle synchronous read (no async reset so Vivado infers Block RAM)
    always_ff @(posedge clk) begin
        rdata_o <= mem[word_addr];
    end
endmodule
