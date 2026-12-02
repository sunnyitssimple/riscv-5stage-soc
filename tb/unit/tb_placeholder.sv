`timescale 1ns/1ps

module tb_placeholder;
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
        @(posedge clk);      // 5 ns: DUT samples rst_n = 0 -> heartbeat <= 0
        #1;                  // 6 ns: release reset safely away from clock edge
        rst_n = 1'b1;

        @(posedge clk);      // 15 ns: DUT samples rst_n = 1 -> heartbeat <= 1 (NBA)
        cycles = cycles + 1;
        #1;                  // 16 ns: wait past NBA region before checking

        if (heartbeat === 1'b1) begin
            $display("RESULT: PASS cycles=%0d", cycles);
        end else begin
            $display("RESULT: FAIL cycles=%0d", cycles);
        end
        $finish;
    end
endmodule
