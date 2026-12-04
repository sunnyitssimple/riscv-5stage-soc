module clint (
    input  logic        clk,
    input  logic        rst_n,

    // Read port (address presented from EX; data returned in MEM on next cycle)
    input  logic        ren_i,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [15:0] raddr_i,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0] rdata_o,

    // Write port (driven from MEM, already gated by !trap_squash in core)
    input  logic        wen_i,
    input  logic [3:0]  wstrb_i,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [15:0] waddr_i,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [31:0] wdata_i,

    // Registered unsigned comparison output (mtime >= mtimecmp) -> mip.MTIP
    output logic        timer_irq_o
);
    // Word-aligned offsets inside the 64 KB CLINT window (0x0200_0000)
    localparam logic [13:0] OFF_MTIMECMP_LO = 14'h1000; // 0x4000 >> 2
    localparam logic [13:0] OFF_MTIMECMP_HI = 14'h1001; // 0x4004 >> 2
    localparam logic [13:0] OFF_MTIME_LO    = 14'h2FFE; // 0xBFF8 >> 2
    localparam logic [13:0] OFF_MTIME_HI    = 14'h2FFF; // 0xBFFC >> 2

    logic [63:0] mtime_q;
    logic [63:0] mtimecmp_q;
    logic        timer_irq_q;

    logic [63:0] mtime_next;
    logic [63:0] mtimecmp_next;

    logic [13:0] r_off;
    logic [13:0] w_off;

    assign r_off = raddr_i[15:2];
    assign w_off = waddr_i[15:2];

    function automatic logic [31:0] apply_wstrb(
        input logic [31:0] old_val,
        input logic [31:0] new_val,
        input logic [3:0]  strb
    );
        logic [31:0] res;
        res[7:0]   = strb[0] ? new_val[7:0]   : old_val[7:0];
        res[15:8]  = strb[1] ? new_val[15:8]  : old_val[15:8];
        res[23:16] = strb[2] ? new_val[23:16] : old_val[23:16];
        res[31:24] = strb[3] ? new_val[31:24] : old_val[31:24];
        return res;
    endfunction

    // Compute next register state so timer_irq_q updates cleanly with zero extra lag
    always_comb begin
        mtime_next    = mtime_q + 64'd1;
        mtimecmp_next = mtimecmp_q;

        if (wen_i) begin
            case (w_off)
                OFF_MTIMECMP_LO: mtimecmp_next[31:0]  = apply_wstrb(mtimecmp_q[31:0],  wdata_i, wstrb_i);
                OFF_MTIMECMP_HI: mtimecmp_next[63:32] = apply_wstrb(mtimecmp_q[63:32], wdata_i, wstrb_i);
                OFF_MTIME_LO:    mtime_next[31:0]     = apply_wstrb(mtime_q[31:0],     wdata_i, wstrb_i);
                OFF_MTIME_HI:    mtime_next[63:32]    = apply_wstrb(mtime_q[63:32],    wdata_i, wstrb_i);
                default: ;
            endcase
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mtime_q     <= 64'h0000_0000_0000_0000;
            mtimecmp_q  <= 64'hFFFF_FFFF_FFFF_FFFF;
            timer_irq_q <= 1'b0;
            rdata_o     <= 32'h0000_0000;
        end else begin
            mtime_q     <= mtime_next;
            mtimecmp_q  <= mtimecmp_next;
            timer_irq_q <= (mtime_next >= mtimecmp_next);

            if (ren_i) begin
                case (r_off)
                    OFF_MTIMECMP_LO: rdata_o <= mtimecmp_q[31:0];
                    OFF_MTIMECMP_HI: rdata_o <= mtimecmp_q[63:32];
                    OFF_MTIME_LO:    rdata_o <= mtime_q[31:0];
                    OFF_MTIME_HI:    rdata_o <= mtime_q[63:32];
                    default:         rdata_o <= 32'h0000_0000;
                endcase
            end
        end
    end

    assign timer_irq_o = timer_irq_q;
endmodule
