`timescale 1ns/1ps

module tb_soc;
    localparam logic [31:0] HALT_ADDR = 32'h4000_0000;

    logic        clk   = 1'b0;
    logic        rst_n = 1'b0;

    logic        uart_tx;
    logic        uart_rx;
    logic [15:0] gpio_out;
    logic [15:0] gpio_in = 16'hA55A;

    // Physical serial loopback so bare-metal tests can verify 8N1 TX -> RX
    assign uart_rx = uart_tx;

    integer cycles        = 0;
    integer retired_insts = 0;
    integer trap_count    = 0;
    integer max_cycles    = 50000;
    integer trace_fd      = 0;
    integer uart_fd       = 0;

    reg [8*256-1:0] imem_file;
    reg [8*256-1:0] dmem_file;
    reg [8*256-1:0] trace_file;
    reg [8*256-1:0] uart_log_file;
    reg [8*256-1:0] vcd_file;

    // 1-cycle delayed MEM store signals so each store logs with its WB retirement
    logic        wb_store_wen;
    logic [31:0] wb_store_addr;
    logic [31:0] wb_store_data;
    logic [3:0]  wb_store_strb;

    soc_top dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .uart_tx_o  (uart_tx),
        .uart_rx_i  (uart_rx),
        .gpio_out_o (gpio_out),
        .gpio_in_i  (gpio_in)
    );

    always #5 clk = ~clk;

    initial begin
        if ($value$plusargs("MAX_CYCLES=%d", max_cycles)) begin
            // Use caller-specified watchdog limit
        end

        if ($value$plusargs("VCD=%s", vcd_file)) begin
            $dumpfile(vcd_file);
            $dumpvars(0, tb_soc);
        end

        if ($value$plusargs("TRACE=%s", trace_file)) begin
            trace_fd = $fopen(trace_file, "w");
            if (trace_fd == 0) begin
                $display("ERROR: failed to open trace file %0s", trace_file);
                $finish;
            end
        end

        if ($value$plusargs("UART_LOG=%s", uart_log_file)) begin
            uart_fd = $fopen(uart_log_file, "w");
            if (uart_fd == 0) begin
                $display("ERROR: failed to open UART log file %0s", uart_log_file);
                $finish;
            end
        end

        // Wait 1 ns so imem/dmem initial default loops finish cleanly before $readmemh
        #1;
        if ($value$plusargs("IMEM=%s", imem_file)) begin
            $readmemh(imem_file, dut.u_imem.mem);
        end else begin
            $display("ERROR: missing +IMEM=<path> plusarg");
            $finish;
        end

        if ($value$plusargs("DMEM=%s", dmem_file)) begin
            $readmemh(dmem_file, dut.u_dmem.mem);
        end

        // Release reset cleanly after 2 rising edges
        repeat (2) @(posedge clk);
        #1;
        rst_n = 1'b1;
    end

    // Pipeline MEM-stage store info by 1 cycle to align with WB retirement
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_store_wen  <= 1'b0;
            wb_store_addr <= 32'b0;
            wb_store_data <= 32'b0;
            wb_store_strb <= 4'b0;
        end else begin
            wb_store_wen  <= dut.dmem_wen;
            wb_store_addr <= dut.dmem_waddr;
            wb_store_data <= dut.dmem_wdata;
            wb_store_strb <= dut.dmem_wstrb;
        end
    end

    // Cycle counter, UART TX logger, retirement & trap monitor, halt detector, watchdog
    always @(posedge clk) begin
        if (rst_n) begin
            cycles <= cycles + 1;

            // Log every byte accepted into the UART TX FIFO
            if (dut.u_uart.tx_push && (uart_fd != 0)) begin
                $fwrite(uart_fd, "%c", dut.uart_wdata[7:0]);
            end

            // Log hardware trap entry at the MEM commit point
            if (dut.u_core.trap_enter) begin
                trap_count <= trap_count + 1;
                if (trace_fd != 0) begin
                    $fwrite(trace_fd, "TRAP mcause=0x%08x mepc=0x%08x mtval=0x%08x next_pc=0x%08x\n",
                            dut.u_core.trap_mcause, dut.u_core.trap_mepc,
                            dut.u_core.trap_mtval, dut.u_core.trap_redirect_pc);
                end
            end else if (dut.u_core.mret_exec) begin
                if (trace_fd != 0) begin
                    $fwrite(trace_fd, "MRET target_pc=0x%08x\n",
                            dut.u_core.trap_redirect_pc);
                end
            end

            // Retirement monitor: logs every valid instruction leaving WB
            if (dut.u_core.mem_wb_valid) begin
                retired_insts <= retired_insts + 1;

                if (trace_fd != 0) begin
                    $fwrite(trace_fd, "pc=0x%08x instr=0x%08x",
                            dut.u_core.mem_wb_pc, dut.u_core.mem_wb_instr);
                    if (dut.u_core.wb_reg_wen && (dut.u_core.wb_rd_addr != 5'd0)) begin
                        $fwrite(trace_fd, " rd=x%02d val=0x%08x",
                                dut.u_core.wb_rd_addr, dut.u_core.wb_rd_data);
                    end
                    if (wb_store_wen) begin
                        $fwrite(trace_fd, " mem_addr=0x%08x mem_data=0x%08x strb=0x%1x",
                                wb_store_addr, wb_store_data, wb_store_strb);
                    end
                    $fwrite(trace_fd, "\n");
                end

                // Check halt / tohost write upon retirement of the halt store
                if (wb_store_wen && (wb_store_addr == HALT_ADDR)) begin
                    if (trace_fd != 0) $fclose(trace_fd);
                    if (uart_fd != 0)  $fclose(uart_fd);
                    if (wb_store_data == 32'd1) begin
                        $display("RESULT: PASS cycles=%0d retired=%0d traps=%0d gpio_out=0x%04x",
                                 cycles + 1, retired_insts + 1, trap_count, gpio_out);
                    end else begin
                        $display("RESULT: FAIL code=%0d cycles=%0d retired=%0d traps=%0d gpio_out=0x%04x",
                                 wb_store_data, cycles + 1, retired_insts + 1, trap_count, gpio_out);
                    end
                    $finish;
                end
            end

            // Watchdog timeout prevents hung pipelines from stalling CI
            if (cycles >= max_cycles) begin
                if (trace_fd != 0) $fclose(trace_fd);
                if (uart_fd != 0)  $fclose(uart_fd);
                $display("RESULT: FAIL timeout=1 pc=0x%08x cycles=%0d retired=%0d traps=%0d",
                         dut.u_core.pc_reg, cycles, retired_insts, trap_count);
                $finish;
            end
        end
    end
endmodule
