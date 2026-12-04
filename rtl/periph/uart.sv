module uart #(
    parameter logic [15:0] DEFAULT_CLKDIV = 16'd868 // 100 MHz / 115200 baud
) (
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

    // Serial pins
    output logic        tx_o,
    input  logic        rx_i
);
    // Word-aligned offsets inside the 64 KB UART window (0x2000_0000)
    localparam logic [13:0] OFF_TXDATA = 14'h0000; // 0x00 >> 2
    localparam logic [13:0] OFF_RXDATA = 14'h0001; // 0x04 >> 2
    localparam logic [13:0] OFF_STATUS = 14'h0002; // 0x08 >> 2
    localparam logic [13:0] OFF_CLKDIV = 14'h0003; // 0x0C >> 2

    localparam int             FIFO_DEPTH = 16;
    localparam int             PTR_W      = 4;
    localparam logic [PTR_W:0] PTR_ONE    = {{PTR_W{1'b0}}, 1'b1};

    localparam logic        TX_IDLE  = 1'b0;
    localparam logic        TX_SHIFT = 1'b1;

    localparam logic [1:0]  RX_IDLE  = 2'd0;
    localparam logic [1:0]  RX_START = 2'd1;
    localparam logic [1:0]  RX_DATA  = 2'd2;
    localparam logic [1:0]  RX_STOP  = 2'd3;

    logic [13:0] r_off;
    logic [13:0] w_off;
    assign r_off = raddr_i[15:2];
    assign w_off = waddr_i[15:2];

    // =========================================================================
    // Baud Divider & Safe Minimum Clamp (>= 4 clocks/bit for mid-bit RX sample)
    // =========================================================================
    logic [15:0] clkdiv_q;
    logic [15:0] eff_div;
    logic [15:0] half_div_wait;

    assign eff_div       = (clkdiv_q < 16'd4) ? 16'd4 : clkdiv_q;
    assign half_div_wait = {1'b0, eff_div[15:1]} - 16'd2;

    // =========================================================================
    // TX FIFO & 8N1 Transmitter
    // =========================================================================
    logic [7:0]       tx_fifo [0:FIFO_DEPTH-1];
    logic [PTR_W:0]   tx_wptr_q;
    logic [PTR_W:0]   tx_rptr_q;
    logic             tx_full;
    logic             tx_empty;
    logic [7:0]       tx_head_byte;

    logic             tx_state_q;
    logic [9:0]       tx_shift_q;
    logic [15:0]      tx_clk_cnt_q;
    logic [3:0]       tx_bit_idx_q;
    logic             tx_busy;

    logic             tx_push;
    logic             tx_pop;

    assign tx_empty     = (tx_wptr_q == tx_rptr_q);
    assign tx_full      = (tx_wptr_q[PTR_W] != tx_rptr_q[PTR_W]) &&
                          (tx_wptr_q[PTR_W-1:0] == tx_rptr_q[PTR_W-1:0]);
    assign tx_head_byte = tx_fifo[tx_rptr_q[PTR_W-1:0]];
    assign tx_busy      = (tx_state_q == TX_SHIFT);
    assign tx_o         = tx_shift_q[0];

    assign tx_push = wen_i && (w_off == OFF_TXDATA) && wstrb_i[0] && !tx_full;
    assign tx_pop  = (tx_state_q == TX_IDLE) && !tx_empty;

    // =========================================================================
    // RX Synchronizer, Falling-Edge Detector, 8N1 Receiver & RX FIFO
    // =========================================================================
    logic             rx_sync1_q;
    logic             rx_sync2_q;
    logic             rx_prev_q;
    logic             rx_fall;

    logic [7:0]       rx_fifo [0:FIFO_DEPTH-1];
    logic [PTR_W:0]   rx_wptr_q;
    logic [PTR_W:0]   rx_rptr_q;
    logic             rx_full;
    logic             rx_empty;
    logic [7:0]       rx_head_byte;

    logic [1:0]       rx_state_q;
    logic [7:0]       rx_shift_q;
    logic [15:0]      rx_clk_cnt_q;
    logic [3:0]       rx_bit_idx_q;

    logic             rx_push;
    logic             rx_pop;

    assign rx_fall      = rx_prev_q && !rx_sync2_q;
    assign rx_empty     = (rx_wptr_q == rx_rptr_q);
    assign rx_full      = (rx_wptr_q[PTR_W] != rx_rptr_q[PTR_W]) &&
                          (rx_wptr_q[PTR_W-1:0] == rx_rptr_q[PTR_W-1:0]);
    assign rx_head_byte = rx_fifo[rx_rptr_q[PTR_W-1:0]];

    assign rx_push = (rx_state_q == RX_STOP) && (rx_clk_cnt_q == 16'd0) &&
                     rx_sync2_q && !rx_full;
    assign rx_pop  = ren_i && (r_off == OFF_RXDATA) && !rx_empty;

    // =========================================================================
    // Synchronous State Logic
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clkdiv_q     <= DEFAULT_CLKDIV;
            rdata_o      <= 32'b0;

            tx_wptr_q    <= '0;
            tx_rptr_q    <= '0;
            tx_state_q   <= TX_IDLE;
            tx_shift_q   <= 10'h3FF; // Line idles HIGH
            tx_clk_cnt_q <= 16'd0;
            tx_bit_idx_q <= 4'd0;

            rx_sync1_q   <= 1'b1;
            rx_sync2_q   <= 1'b1;
            rx_prev_q    <= 1'b1;
            rx_wptr_q    <= '0;
            rx_rptr_q    <= '0;
            rx_state_q   <= RX_IDLE;
            rx_shift_q   <= 8'b0;
            rx_clk_cnt_q <= 16'd0;
            rx_bit_idx_q <= 4'd0;
        end else begin
            // 1. 2-flop input synchronizer + falling-edge history on RX pin
            rx_sync1_q <= rx_i;
            rx_sync2_q <= rx_sync1_q;
            rx_prev_q  <= rx_sync2_q;

            // 2. MMIO Writes
            if (wen_i && (w_off == OFF_CLKDIV)) begin
                if (wstrb_i[0]) clkdiv_q[7:0]  <= wdata_i[7:0];
                if (wstrb_i[1]) clkdiv_q[15:8] <= wdata_i[15:8];
            end

            if (tx_push) begin
                tx_fifo[tx_wptr_q[PTR_W-1:0]] <= wdata_i[7:0];
                tx_wptr_q <= tx_wptr_q + PTR_ONE;
            end

            // 3. TX FSM
            if (tx_state_q == TX_IDLE) begin
                if (tx_pop) begin
                    // Frame: {stop=1, data[7:0], start=0}
                    tx_shift_q   <= {1'b1, tx_head_byte, 1'b0};
                    tx_rptr_q    <= tx_rptr_q + PTR_ONE;
                    tx_clk_cnt_q <= eff_div - 16'd1;
                    tx_bit_idx_q <= 4'd0;
                    tx_state_q   <= TX_SHIFT;
                end
            end else begin
                if (tx_clk_cnt_q == 16'd0) begin
                    tx_shift_q <= {1'b1, tx_shift_q[9:1]};
                    if (tx_bit_idx_q == 4'd9) begin
                        tx_state_q <= TX_IDLE;
                    end else begin
                        tx_bit_idx_q <= tx_bit_idx_q + 4'd1;
                        tx_clk_cnt_q <= eff_div - 16'd1;
                    end
                end else begin
                    tx_clk_cnt_q <= tx_clk_cnt_q - 16'd1;
                end
            end

            // 4. RX FSM (falling-edge triggered so bad stop bits / breaks stay idle)
            case (rx_state_q)
                RX_IDLE: begin
                    if (rx_fall) begin
                        rx_clk_cnt_q <= half_div_wait;
                        rx_state_q   <= RX_START;
                    end
                end

                RX_START: begin
                    if (rx_clk_cnt_q == 16'd0) begin
                        if (!rx_sync2_q) begin
                            // Confirmed valid start bit at mid-bit
                            rx_clk_cnt_q <= eff_div - 16'd1;
                            rx_bit_idx_q <= 4'd0;
                            rx_state_q   <= RX_DATA;
                        end else begin
                            // Short low glitch rejected
                            rx_state_q <= RX_IDLE;
                        end
                    end else begin
                        rx_clk_cnt_q <= rx_clk_cnt_q - 16'd1;
                    end
                end

                RX_DATA: begin
                    if (rx_clk_cnt_q == 16'd0) begin
                        rx_shift_q   <= {rx_sync2_q, rx_shift_q[7:1]};
                        rx_clk_cnt_q <= eff_div - 16'd1;
                        if (rx_bit_idx_q == 4'd7) begin
                            rx_state_q <= RX_STOP;
                        end else begin
                            rx_bit_idx_q <= rx_bit_idx_q + 4'd1;
                        end
                    end else begin
                        rx_clk_cnt_q <= rx_clk_cnt_q - 16'd1;
                    end
                end

                RX_STOP: begin
                    if (rx_clk_cnt_q == 16'd0) begin
                        rx_state_q <= RX_IDLE;
                    end else begin
                        rx_clk_cnt_q <= rx_clk_cnt_q - 16'd1;
                    end
                end
            endcase

            if (rx_push) begin
                rx_fifo[rx_wptr_q[PTR_W-1:0]] <= rx_shift_q;
                rx_wptr_q <= rx_wptr_q + PTR_ONE;
            end

            if (rx_pop) begin
                rx_rptr_q <= rx_rptr_q + PTR_ONE;
            end

            // 5. 1-Cycle Synchronous MMIO Read
            if (ren_i) begin
                case (r_off)
                    OFF_TXDATA: rdata_o <= 32'b0;
                    OFF_RXDATA: rdata_o <= rx_empty ? 32'h8000_0000
                                                    : {24'b0, rx_head_byte};
                    OFF_STATUS: rdata_o <= {27'b0, tx_busy, rx_full, !rx_empty, tx_empty, tx_full};
                    OFF_CLKDIV: rdata_o <= {16'b0, clkdiv_q};
                    default:    rdata_o <= 32'b0;
                endcase
            end
        end
    end
endmodule
