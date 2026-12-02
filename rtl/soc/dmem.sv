module dmem #(
    parameter int    DEPTH     = 8192, // 8192 x 32-bit = 32 KB
    parameter string INIT_FILE = ""
) (
    input  logic        clk,

    // Read port (driven from EX stage)
    input  logic        ren_i,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] raddr_i,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0] rdata_o,

    // Write port (driven from MEM stage, byte-enabled)
    input  logic        wen_i,
    input  logic [3:0]  wstrb_i,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] waddr_i,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [31:0] wdata_i
);
    localparam int ADDR_W = $clog2(DEPTH);

    logic [31:0]       mem [0:DEPTH-1];
    logic [ADDR_W-1:0] r_word_addr;
    logic [ADDR_W-1:0] w_word_addr;

    assign r_word_addr = raddr_i[ADDR_W+1:2];
    assign w_word_addr = waddr_i[ADDR_W+1:2];

    integer i;
    initial begin
        for (i = 0; i < DEPTH; i = i + 1) begin
            mem[i] = 32'h0000_0000;
        end
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end
    end

    // Synchronous byte-enabled write port (Vivado simple dual-port BRAM pattern)
    always_ff @(posedge clk) begin
        if (wen_i) begin
            if (wstrb_i[0]) mem[w_word_addr][7:0]   <= wdata_i[7:0];
            if (wstrb_i[1]) mem[w_word_addr][15:8]  <= wdata_i[15:8];
            if (wstrb_i[2]) mem[w_word_addr][23:16] <= wdata_i[23:16];
            if (wstrb_i[3]) mem[w_word_addr][31:24] <= wdata_i[31:24];
        end
    end

    // 1-cycle synchronous read port
    always_ff @(posedge clk) begin
        if (ren_i) begin
            rdata_o <= mem[r_word_addr];
        end
    end
endmodule
