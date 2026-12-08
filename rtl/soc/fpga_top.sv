module fpga_top #(
    parameter IMEM_INIT = "",
    parameter DMEM_INIT = ""
) (
    input  logic        clk,       // 100 MHz Basys 3 onboard oscillator (W5)
    input  logic        btnC,      // Active-HIGH center pushbutton reset (U18)
    input  logic        uart_rx_i, // USB-UART RX into FPGA (B18 / RsRx)
    output logic        uart_tx_o, // USB-UART TX out of FPGA (A18 / RsTx)
    input  logic [15:0] sw,        // 16 slide switches
    output logic [15:0] led        // 16 user LEDs
);
  // Synchronized button + 16-cycle Power-On Reset (POR) bridge.
    // Artix-7 bitstreams synthesize declaration initializers into FDRE INIT values.
`ifdef VERILATOR
    logic [1:0] btn_sync_q;
    logic [4:0] por_cnt_q;
    logic       rst_n_q;
`else
    logic [1:0] btn_sync_q = 2'b11;
    logic [4:0] por_cnt_q  = 5'd0;
    logic       rst_n_q    = 1'b0;
`endif
    always_ff @(posedge clk) begin
        btn_sync_q <= {btn_sync_q[0], btnC};

        if (btn_sync_q[1]) begin
            por_cnt_q <= 5'd0;
            rst_n_q   <= 1'b0;
        end else if (!por_cnt_q[4]) begin
            por_cnt_q <= por_cnt_q + 5'd1;
            rst_n_q   <= 1'b0;
        end else begin
            rst_n_q   <= 1'b1;
        end
    end

    soc_top #(
        .IMEM_DEPTH          (8192),
        .DMEM_DEPTH          (8192),
        .IMEM_INIT           (IMEM_INIT),
        .DMEM_INIT           (DMEM_INIT),
        .UART_DEFAULT_CLKDIV (16'd868) // 100 MHz / 115200 baud
    ) u_soc (
        .clk        (clk),
        .rst_n      (rst_n_q),
        .uart_tx_o  (uart_tx_o),
        .uart_rx_i  (uart_rx_i),
        .gpio_out_o (led),
        .gpio_in_i  (sw)
    );
endmodule
