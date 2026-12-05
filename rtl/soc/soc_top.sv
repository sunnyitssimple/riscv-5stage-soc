module soc_top #(
    parameter int          IMEM_DEPTH          = 8192, // 32 KB
    parameter int          DMEM_DEPTH          = 8192, // 32 KB
    parameter              IMEM_INIT           = "",
    parameter              DMEM_INIT           = "",
    parameter logic [15:0] UART_DEFAULT_CLKDIV = 16'd868 // 100 MHz / 115200 baud
) (
    input  logic        clk,
    input  logic        rst_n,

    // UART serial pins
    output logic        uart_tx_o,
    input  logic        uart_rx_i,

    // GPIO pins (16 LEDs / 16 switches on Basys 3)
    output logic [15:0] gpio_out_o,
    input  logic [15:0] gpio_in_i
);
    // Core <-> Instruction Memory
    logic [31:0] imem_addr;
    logic [31:0] imem_rdata;

    // Core <-> Bus Interconnect (names kept for tb_soc retirement/halt monitor)
    logic        dmem_ren;
    logic [31:0] dmem_raddr;
    logic [31:0] core_dmem_rdata;

    logic        dmem_wen;
    logic [31:0] dmem_waddr;
    logic [31:0] dmem_wdata;
    logic [3:0]  dmem_wstrb;

    // Bus <-> DMEM
    logic        ram_ren;
    logic [31:0] ram_raddr;
    logic [31:0] ram_rdata;
    logic        ram_wen;
    logic [31:0] ram_waddr;
    logic [31:0] ram_wdata;
    logic [3:0]  ram_wstrb;

    // Bus <-> CLINT
    logic        clint_ren;
    logic [15:0] clint_raddr;
    logic [31:0] clint_rdata;
    logic        clint_wen;
    logic [15:0] clint_waddr;
    logic [31:0] clint_wdata;
    logic [3:0]  clint_wstrb;
    logic        timer_irq;

    // Bus <-> UART
    logic        uart_ren;
    logic [15:0] uart_raddr;
    logic [31:0] uart_rdata;
    logic        uart_wen;
    logic [15:0] uart_waddr;
    logic [31:0] uart_wdata;
    logic [3:0]  uart_wstrb;

    // Bus <-> GPIO
    logic        gpio_ren;
    logic [15:0] gpio_raddr;
    logic [31:0] gpio_rdata;
    logic        gpio_wen;
    logic [15:0] gpio_waddr;
    logic [31:0] gpio_wdata;
    logic [3:0]  gpio_wstrb;

    bus_interconnect u_bus (
        .clk           (clk),
        .rst_n         (rst_n),
        .core_ren_i    (dmem_ren),
        .core_raddr_i  (dmem_raddr),
        .core_rdata_o  (core_dmem_rdata),
        .core_wen_i    (dmem_wen),
        .core_waddr_i  (dmem_waddr),
        .core_wdata_i  (dmem_wdata),
        .core_wstrb_i  (dmem_wstrb),

        .dmem_ren_o    (ram_ren),
        .dmem_raddr_o  (ram_raddr),
        .dmem_rdata_i  (ram_rdata),
        .dmem_wen_o    (ram_wen),
        .dmem_waddr_o  (ram_waddr),
        .dmem_wdata_o  (ram_wdata),
        .dmem_wstrb_o  (ram_wstrb),

        .clint_ren_o   (clint_ren),
        .clint_raddr_o (clint_raddr),
        .clint_rdata_i (clint_rdata),
        .clint_wen_o   (clint_wen),
        .clint_waddr_o (clint_waddr),
        .clint_wdata_o (clint_wdata),
        .clint_wstrb_o (clint_wstrb),

        .uart_ren_o    (uart_ren),
        .uart_raddr_o  (uart_raddr),
        .uart_rdata_i  (uart_rdata),
        .uart_wen_o    (uart_wen),
        .uart_waddr_o  (uart_waddr),
        .uart_wdata_o  (uart_wdata),
        .uart_wstrb_o  (uart_wstrb),

        .gpio_ren_o    (gpio_ren),
        .gpio_raddr_o  (gpio_raddr),
        .gpio_rdata_i  (gpio_rdata),
        .gpio_wen_o    (gpio_wen),
        .gpio_waddr_o  (gpio_waddr),
        .gpio_wdata_o  (gpio_wdata),
        .gpio_wstrb_o  (gpio_wstrb)
    );

    imem #(
        .DEPTH     (IMEM_DEPTH),
        .INIT_FILE (IMEM_INIT)
    ) u_imem (
        .clk     (clk),
        .addr_i  (imem_addr),
        .rdata_o (imem_rdata)
    );

    dmem #(
        .DEPTH     (DMEM_DEPTH),
        .INIT_FILE (DMEM_INIT)
    ) u_dmem (
        .clk     (clk),
        .ren_i   (ram_ren),
        .raddr_i (ram_raddr),
        .rdata_o (ram_rdata),
        .wen_i   (ram_wen),
        .wstrb_i (ram_wstrb),
        .waddr_i (ram_waddr),
        .wdata_i (ram_wdata)
    );

    clint u_clint (
        .clk         (clk),
        .rst_n       (rst_n),
        .ren_i       (clint_ren),
        .raddr_i     (clint_raddr),
        .rdata_o     (clint_rdata),
        .wen_i       (clint_wen),
        .wstrb_i     (clint_wstrb),
        .waddr_i     (clint_waddr),
        .wdata_i     (clint_wdata),
        .timer_irq_o (timer_irq)
    );

    uart #(
        .DEFAULT_CLKDIV (UART_DEFAULT_CLKDIV)
    ) u_uart (
        .clk     (clk),
        .rst_n   (rst_n),
        .ren_i   (uart_ren),
        .raddr_i (uart_raddr),
        .rdata_o (uart_rdata),
        .wen_i   (uart_wen),
        .wstrb_i (uart_wstrb),
        .waddr_i (uart_waddr),
        .wdata_i (uart_wdata),
        .tx_o    (uart_tx_o),
        .rx_i    (uart_rx_i)
    );

    gpio u_gpio (
        .clk        (clk),
        .rst_n      (rst_n),
        .ren_i      (gpio_ren),
        .raddr_i    (gpio_raddr),
        .rdata_o    (gpio_rdata),
        .wen_i      (gpio_wen),
        .wstrb_i    (gpio_wstrb),
        .waddr_i    (gpio_waddr),
        .wdata_i    (gpio_wdata),
        .gpio_out_o (gpio_out_o),
        .gpio_in_i  (gpio_in_i)
    );

    riscv_core u_core (
        .clk          (clk),
        .rst_n        (rst_n),
        .imem_addr_o  (imem_addr),
        .imem_rdata_i (imem_rdata),
        .dmem_ren_o   (dmem_ren),
        .dmem_raddr_o (dmem_raddr),
        .dmem_rdata_i (core_dmem_rdata),
        .dmem_wen_o   (dmem_wen),
        .dmem_waddr_o (dmem_waddr),
        .dmem_wdata_o (dmem_wdata),
        .dmem_wstrb_o (dmem_wstrb),
        .timer_irq_i  (timer_irq)
    );
endmodule
