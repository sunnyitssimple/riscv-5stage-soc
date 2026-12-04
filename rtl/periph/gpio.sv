module gpio (
    input  logic        clk,
    input  logic        rst_n,

    // Read port (address presented in EX; rdata_o valid in MEM on next cycle)
    input  logic        ren_i,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [15:0] raddr_i,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0] rdata_o,

    // Write port (driven from MEM, already gated by !trap_squash in core)
    input  logic        wen_i,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [3:0]  wstrb_i,
    input  logic [15:0] waddr_i,
    input  logic [31:0] wdata_i,
    /* verilator lint_on UNUSEDSIGNAL */

    // External pins (16 LEDs / 16 switches on Basys 3)
    output logic [15:0] gpio_out_o,
    input  logic [15:0] gpio_in_i
);
    // Word-aligned offsets inside the 64 KB GPIO window (0x2001_0000)
    localparam logic [13:0] OFF_OUT     = 14'h0000; // 0x00 >> 2 (RW)
    localparam logic [13:0] OFF_IN      = 14'h0001; // 0x04 >> 2 (R)
    localparam logic [13:0] OFF_OUT_SET = 14'h0002; // 0x08 >> 2 (W: atomic OR)
    localparam logic [13:0] OFF_OUT_CLR = 14'h0003; // 0x0C >> 2 (W: atomic AND-NOT)
    localparam logic [13:0] OFF_OUT_TGL = 14'h0004; // 0x10 >> 2 (W: atomic XOR)

    logic [13:0] r_off;
    logic [13:0] w_off;
    logic [15:0] byte_mask;
    logic [15:0] masked_wdata;

    logic [15:0] out_q;
    logic [15:0] in_sync1_q;
    logic [15:0] in_sync2_q;

    assign r_off        = raddr_i[15:2];
    assign w_off        = waddr_i[15:2];
    assign byte_mask    = {{8{wstrb_i[1]}}, {8{wstrb_i[0]}}};
    assign masked_wdata = wdata_i[15:0] & byte_mask;
    assign gpio_out_o   = out_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_q      <= 16'h0000;
            in_sync1_q <= 16'h0000;
            in_sync2_q <= 16'h0000;
            rdata_o    <= 32'h0000_0000;
        end else begin
            // 2-flop input synchronizer for external switches/buttons
            in_sync1_q <= gpio_in_i;
            in_sync2_q <= in_sync1_q;

            // MMIO Writes
            if (wen_i) begin
                case (w_off)
                    OFF_OUT:     out_q <= (out_q & ~byte_mask) | masked_wdata;
                    OFF_OUT_SET: out_q <= out_q | masked_wdata;
                    OFF_OUT_CLR: out_q <= out_q & ~masked_wdata;
                    OFF_OUT_TGL: out_q <= out_q ^ masked_wdata;
                    default: ;
                endcase
            end

            // 1-Cycle Synchronous MMIO Read
            if (ren_i) begin
                case (r_off)
                    OFF_OUT: rdata_o <= {16'b0, out_q};
                    OFF_IN:  rdata_o <= {16'b0, in_sync2_q};
                    default: rdata_o <= 32'h0000_0000;
                endcase
            end
        end
    end
endmodule
