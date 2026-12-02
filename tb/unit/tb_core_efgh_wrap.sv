`timescale 1ns/1ps

module tb_core_efgh_wrap (
    input logic clk,
    input logic rst_n
);
    logic [31:0] imem_addr;
    logic [31:0] imem_rdata;
    logic        dmem_ren;
    logic [31:0] dmem_raddr;
    logic [31:0] dmem_rdata;
    logic        dmem_wen;
    logic [31:0] dmem_waddr;
    logic [31:0] dmem_wdata;
    logic [3:0]  dmem_wstrb;

    imem #(
        .DEPTH     (1024),
        .INIT_FILE ("step_efgh_imem.hex")
    ) u_imem (
        .clk     (clk),
        .addr_i  (imem_addr),
        .rdata_o (imem_rdata)
    );

    dmem #(
        .DEPTH     (1024),
        .INIT_FILE ("step_efgh_dmem.hex")
    ) u_dmem (
        .clk     (clk),
        .ren_i   (dmem_ren),
        .raddr_i (dmem_raddr),
        .rdata_o (dmem_rdata),
        .wen_i   (dmem_wen),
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
        .dmem_rdata_i (dmem_rdata),
        .dmem_wen_o   (dmem_wen),
        .dmem_waddr_o (dmem_waddr),
        .dmem_wdata_o (dmem_wdata),
        .dmem_wstrb_o (dmem_wstrb),
        .timer_irq_i  (1'b0)
    );
endmodule
