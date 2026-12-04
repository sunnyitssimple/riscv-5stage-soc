module bus_interconnect (
    input  logic        clk,
    input  logic        rst_n,

    // Core data/MMIO master interface (split read/write ports)
    input  logic        core_ren_i,
    input  logic [31:0] core_raddr_i,
    output logic [31:0] core_rdata_o,

    input  logic        core_wen_i,
    input  logic [31:0] core_waddr_i,
    input  logic [31:0] core_wdata_i,
    input  logic [3:0]  core_wstrb_i,

    // Slave 0: DMEM (0x1000_0000 .. 0x1000_7FFF, 32 KB)
    output logic        dmem_ren_o,
    output logic [31:0] dmem_raddr_o,
    input  logic [31:0] dmem_rdata_i,
    output logic        dmem_wen_o,
    output logic [31:0] dmem_waddr_o,
    output logic [31:0] dmem_wdata_o,
    output logic [3:0]  dmem_wstrb_o,

    // Slave 1: CLINT (0x0200_0000 .. 0x0200_FFFF, 64 KB)
    output logic        clint_ren_o,
    output logic [15:0] clint_raddr_o,
    input  logic [31:0] clint_rdata_i,
    output logic        clint_wen_o,
    output logic [15:0] clint_waddr_o,
    output logic [31:0] clint_wdata_o,
    output logic [3:0]  clint_wstrb_o,

    // Slave 2: UART (0x2000_0000 .. 0x2000_FFFF, 64 KB)
    output logic        uart_ren_o,
    output logic [15:0] uart_raddr_o,
    input  logic [31:0] uart_rdata_i,
    output logic        uart_wen_o,
    output logic [15:0] uart_waddr_o,
    output logic [31:0] uart_wdata_o,
    output logic [3:0]  uart_wstrb_o,

    // Slave 3: GPIO (0x2001_0000 .. 0x2001_FFFF, 64 KB)
    output logic        gpio_ren_o,
    output logic [15:0] gpio_raddr_o,
    input  logic [31:0] gpio_rdata_i,
    output logic        gpio_wen_o,
    output logic [15:0] gpio_waddr_o,
    output logic [31:0] gpio_wdata_o,
    output logic [3:0]  gpio_wstrb_o
);
    // Read address decode
    logic sel_dmem_r;
    logic sel_clint_r;
    logic sel_uart_r;
    logic sel_gpio_r;

    assign sel_dmem_r  = (core_raddr_i[31:16] == 16'h1000) && !core_raddr_i[15];
    assign sel_clint_r = (core_raddr_i[31:16] == 16'h0200);
    assign sel_uart_r  = (core_raddr_i[31:16] == 16'h2000);
    assign sel_gpio_r  = (core_raddr_i[31:16] == 16'h2001);

    // Write address decode
    logic sel_dmem_w;
    logic sel_clint_w;
    logic sel_uart_w;
    logic sel_gpio_w;

    assign sel_dmem_w  = (core_waddr_i[31:16] == 16'h1000) && !core_waddr_i[15];
    assign sel_clint_w = (core_waddr_i[31:16] == 16'h0200);
    assign sel_uart_w  = (core_waddr_i[31:16] == 16'h2000);
    assign sel_gpio_w  = (core_waddr_i[31:16] == 16'h2001);

    // Gated read/write enables and address/data fanout
    assign dmem_ren_o    = core_ren_i && sel_dmem_r;
    assign dmem_raddr_o  = core_raddr_i;
    assign dmem_wen_o    = core_wen_i && sel_dmem_w;
    assign dmem_waddr_o  = core_waddr_i;
    assign dmem_wdata_o  = core_wdata_i;
    assign dmem_wstrb_o  = core_wstrb_i;

    assign clint_ren_o   = core_ren_i && sel_clint_r;
    assign clint_raddr_o = core_raddr_i[15:0];
    assign clint_wen_o   = core_wen_i && sel_clint_w;
    assign clint_waddr_o = core_waddr_i[15:0];
    assign clint_wdata_o = core_wdata_i;
    assign clint_wstrb_o = core_wstrb_i;

    assign uart_ren_o    = core_ren_i && sel_uart_r;
    assign uart_raddr_o  = core_raddr_i[15:0];
    assign uart_wen_o    = core_wen_i && sel_uart_w;
    assign uart_waddr_o  = core_waddr_i[15:0];
    assign uart_wdata_o  = core_wdata_i;
    assign uart_wstrb_o  = core_wstrb_i;

    assign gpio_ren_o    = core_ren_i && sel_gpio_r;
    assign gpio_raddr_o  = core_raddr_i[15:0];
    assign gpio_wen_o    = core_wen_i && sel_gpio_w;
    assign gpio_waddr_o  = core_waddr_i[15:0];
    assign gpio_wdata_o  = core_wdata_i;
    assign gpio_wstrb_o  = core_wstrb_i;

    // Register active read slave for 1-cycle synchronous read return mux
    logic [3:0] rsel_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rsel_q <= 4'b0000;
        end else if (core_ren_i) begin
            rsel_q <= {sel_gpio_r, sel_uart_r, sel_clint_r, sel_dmem_r};
        end
    end

    always_comb begin
        case (rsel_q)
            4'b0001: core_rdata_o = dmem_rdata_i;
            4'b0010: core_rdata_o = clint_rdata_i;
            4'b0100: core_rdata_o = uart_rdata_i;
            4'b1000: core_rdata_o = gpio_rdata_i;
            default: core_rdata_o = 32'h0000_0000;
        endcase
    end
endmodule
