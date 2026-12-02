module soc_top #(
    parameter int IMEM_DEPTH = 8192, // 32 KB
    parameter int DMEM_DEPTH = 8192, // 32 KB
    parameter     IMEM_INIT  = "",
    parameter     DMEM_INIT  = ""
) (
    input  logic clk,
    input  logic rst_n
);
    // Core <-> Instruction Memory
    logic [31:0] imem_addr;
    logic [31:0] imem_rdata;

    // Core <-> Data / Peripheral Bus
    logic        dmem_ren;
    logic [31:0] dmem_raddr;
    logic [31:0] core_dmem_rdata;

    logic        dmem_wen;
    logic [31:0] dmem_waddr;
    logic [31:0] dmem_wdata;
    logic [3:0]  dmem_wstrb;

    // Address decode: DMEM occupies 0x1000_0000 .. 0x1000_7FFF (32 KB)
    logic        dmem_sel_r;
    logic        dmem_sel_r_q;
    logic        dmem_sel_w;
    logic [31:0] dmem_ram_rdata;

    assign dmem_sel_r = (dmem_raddr[31:16] == 16'h1000) && !dmem_raddr[15];
    assign dmem_sel_w = (dmem_waddr[31:16] == 16'h1000) && !dmem_waddr[15];

    // Match 1-cycle synchronous BRAM read timing for the read return mux
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dmem_sel_r_q <= 1'b0;
        end else if (dmem_ren) begin
            dmem_sel_r_q <= dmem_sel_r;
        end
    end

    assign core_dmem_rdata = dmem_sel_r_q ? dmem_ram_rdata : 32'b0;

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
        .ren_i   (dmem_ren && dmem_sel_r),
        .raddr_i (dmem_raddr),
        .rdata_o (dmem_ram_rdata),
        .wen_i   (dmem_wen && dmem_sel_w),
        .wstrb_i (dmem_wstrb),
        .waddr_i (dmem_waddr),
        .wdata_i (dmem_wdata)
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
        .timer_irq_i  (1'b0)
    );
endmodule
