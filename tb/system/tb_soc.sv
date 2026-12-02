`timescale 1ns/1ps

module tb_soc;
    logic clk   = 1'b0;
    logic rst_n = 1'b0;
    logic heartbeat;
    integer cycles = 0;

    soc_top dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .heartbeat (heartbeat)
    );

    always #5 clk = ~clk;

    initial begin
        repeat (2) @(posedge clk);
        rst_n = 1'b1;

        repeat (6) begin
            @(posedge clk);
            cycles = cycles + 1;
        end

        if (heartbeat === 1'b0 || heartbeat === 1'b1) begin
            $display("RESULT: PASS cycles=%0d", cycles);
        end else begin
            $display("RESULT: FAIL cycles=%0d", cycles);
        end
        $finish;
    end
endmodule
