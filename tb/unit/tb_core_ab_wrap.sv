`timescale 1ns/1ps

module tb_core_ab_wrap (
    input logic clk,
    input logic rst_n
);
    logic [31:0] imem_addr;
    logic [31:0] imem_rdata;

    imem #(
        .DEPTH     (256),
        .INIT_FILE ("step_ab_imem.hex")
    ) u_imem (
        .clk     (clk),
        .addr_i  (imem_addr),
        .rdata_o (imem_rdata)
    );

    riscv_core u_core (
        .clk          (clk),
        .rst_n        (rst_n),
        .imem_addr_o  (imem_addr),
        .imem_rdata_i (imem_rdata),
        .dmem_ren_o   (),
        .dmem_raddr_o (),
        .dmem_rdata_i (32'b0),
        .dmem_wen_o   (),
        .dmem_waddr_o (),
        .dmem_wdata_o (),
        .dmem_wstrb_o (),
        .timer_irq_i  (1'b0)
    );
endmodule
