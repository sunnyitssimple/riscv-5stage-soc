`timescale 1ns/1ps
// Temporary Phase 0 placeholder - replaced by the real SoC wrapper in CP1.
module soc_top (
    input  logic clk,
    input  logic rst_n,
    output logic heartbeat
);
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            heartbeat <= 1'b0;
        end else begin
            heartbeat <= ~heartbeat;
        end
    end
endmodule
