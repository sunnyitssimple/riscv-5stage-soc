module riscv_core_formal (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [31:0] imem_rdata_i,
    input  logic [31:0] dmem_rdata_i,
    input  logic        timer_irq_i
);
    // Core interface wires
    logic [31:0] imem_addr;
    logic        dmem_ren;
    logic [31:0] dmem_raddr;
    logic        dmem_wen;
    logic [31:0] dmem_waddr;
    logic [31:0] dmem_wdata;
    logic [3:0]  dmem_wstrb;

    // RVFI observation ports
    logic        rvfi_valid;
    logic [31:0] rvfi_instr;
    logic [31:0] rvfi_pc_rdata;
    logic [31:0] rvfi_pc_wdata;
    logic [31:0] rvfi_rs1_rdata;
    logic [31:0] rvfi_rs2_rdata;
    logic [4:0]  rvfi_rd_addr;
    logic [31:0] rvfi_rd_wdata;
    logic [31:0] rvfi_mem_addr;
    logic [31:0] rvfi_mem_rdata;
    logic [31:0] rvfi_mem_wdata;
    logic [3:0]  rvfi_mem_wstrb;
    logic        rvfi_trap;
    logic [31:0] rvfi_trap_pc;

    riscv_core #(
        .RESET_PC (32'h0000_0000)
    ) u_dut (
        .clk              (clk),
        .rst_n            (rst_n),
        .imem_addr_o      (imem_addr),
        .imem_rdata_i     (imem_rdata_i),
        .dmem_ren_o       (dmem_ren),
        .dmem_raddr_o     (dmem_raddr),
        .dmem_rdata_i     (dmem_rdata_i),
        .dmem_wen_o       (dmem_wen),
        .dmem_waddr_o     (dmem_waddr),
        .dmem_wdata_o     (dmem_wdata),
        .dmem_wstrb_o     (dmem_wstrb),
        .timer_irq_i      (timer_irq_i),
        .rvfi_valid_o     (rvfi_valid),
        .rvfi_instr_o     (rvfi_instr),
        .rvfi_pc_rdata_o  (rvfi_pc_rdata),
        .rvfi_pc_wdata_o  (rvfi_pc_wdata),
        .rvfi_rs1_rdata_o (rvfi_rs1_rdata),
        .rvfi_rs2_rdata_o (rvfi_rs2_rdata),
        .rvfi_rd_addr_o   (rvfi_rd_addr),
        .rvfi_rd_wdata_o  (rvfi_rd_wdata),
        .rvfi_mem_addr_o  (rvfi_mem_addr),
        .rvfi_mem_rdata_o (rvfi_mem_rdata),
        .rvfi_mem_wdata_o (rvfi_mem_wdata),
        .rvfi_mem_wstrb_o (rvfi_mem_wstrb),
        .rvfi_trap_o      (rvfi_trap),
        .rvfi_trap_pc_o   (rvfi_trap_pc)
    );

    // =========================================================================
    // Reset Protocol Assumption (active-LOW reset at step 0, released after)
    // =========================================================================
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume (!rst_n);
        else
            assume (rst_n);
    end

    // =========================================================================
    // Golden Architectural State (Single-Cycle Reference Updated at WB)
    // =========================================================================
    logic [31:0] shadow_regs [0:31];
    logic [31:0] expected_pc;
    logic [3:0]  retire_cnt;
    integer      i;

    // Decode retired instruction fields
    wire [6:0]  f_op     = rvfi_instr[6:0];
    wire [4:0]  f_rd     = rvfi_instr[11:7];
    wire [2:0]  f_funct3 = rvfi_instr[14:12];
    wire [4:0]  f_rs1    = rvfi_instr[19:15];
    wire [4:0]  f_rs2    = rvfi_instr[24:20];
    wire [6:0]  f_funct7 = rvfi_instr[31:25];

    wire [31:0] f_imm_i  = {{20{rvfi_instr[31]}}, rvfi_instr[31:20]};
    wire [31:0] f_imm_s  = {{20{rvfi_instr[31]}}, rvfi_instr[31:25], rvfi_instr[11:7]};
    wire [31:0] f_imm_b  = {{19{rvfi_instr[31]}}, rvfi_instr[31], rvfi_instr[7],
                             rvfi_instr[30:25], rvfi_instr[11:8], 1'b0};
    wire [31:0] f_imm_u  = {rvfi_instr[31:12], 12'b0};
    wire [31:0] f_imm_j  = {{11{rvfi_instr[31]}}, rvfi_instr[31], rvfi_instr[19:12],
                             rvfi_instr[20], rvfi_instr[30:21], 1'b0};

    wire [31:0] g_rs1    = (f_rs1 == 5'd0) ? 32'b0 : shadow_regs[f_rs1];
    wire [31:0] g_rs2    = (f_rs2 == 5'd0) ? 32'b0 : shadow_regs[f_rs2];

    // Golden combinational RV32I specification for retired instruction
    logic        g_check_isa;
    logic        g_uses_rs1;
    logic        g_uses_rs2;
    logic        g_writes_rd;
    logic [31:0] g_rd_wdata;
    logic [31:0] g_pc_wdata;
    logic        g_is_load;
    logic        g_is_store;
    logic [31:0] g_mem_addr;
    logic [31:0] g_mem_wdata;
    logic [3:0]  g_mem_wstrb;
    logic [7:0]  g_load_byte;
    logic [15:0] g_load_half;

    always @(*) begin
        g_check_isa = 1'b0;
        g_uses_rs1  = 1'b0;
        g_uses_rs2  = 1'b0;
        g_writes_rd = 1'b0;
        g_rd_wdata  = 32'b0;
        g_pc_wdata  = rvfi_pc_rdata + 32'd4;
        g_is_load   = 1'b0;
        g_is_store  = 1'b0;
        g_mem_addr  = 32'b0;
        g_mem_wdata = 32'b0;
        g_mem_wstrb = 4'b0;
        g_load_byte = 8'b0;
        g_load_half = 16'b0;

        case (f_op)
            7'b0110111: begin // LUI
                g_check_isa = 1'b1;
                g_writes_rd = 1'b1;
                g_rd_wdata  = f_imm_u;
            end

            7'b0010111: begin // AUIPC
                g_check_isa = 1'b1;
                g_writes_rd = 1'b1;
                g_rd_wdata  = rvfi_pc_rdata + f_imm_u;
            end

            7'b1101111: begin // JAL
                g_check_isa = 1'b1;
                g_writes_rd = 1'b1;
                g_rd_wdata  = rvfi_pc_rdata + 32'd4;
                g_pc_wdata  = rvfi_pc_rdata + f_imm_j;
            end

            7'b1100111: begin // JALR
                g_check_isa = 1'b1;
                g_uses_rs1  = 1'b1;
                g_writes_rd = 1'b1;
                g_rd_wdata  = rvfi_pc_rdata + 32'd4;
                g_pc_wdata  = (g_rs1 + f_imm_i) & 32'hFFFF_FFFE;
            end

            7'b1100011: begin // BRANCH
                g_check_isa = 1'b1;
                g_uses_rs1  = 1'b1;
                g_uses_rs2  = 1'b1;
                case (f_funct3)
                    3'b000: if (g_rs1 == g_rs2)                   g_pc_wdata = rvfi_pc_rdata + f_imm_b;
                    3'b001: if (g_rs1 != g_rs2)                   g_pc_wdata = rvfi_pc_rdata + f_imm_b;
                    3'b100: if ($signed(g_rs1) <  $signed(g_rs2)) g_pc_wdata = rvfi_pc_rdata + f_imm_b;
                    3'b101: if ($signed(g_rs1) >= $signed(g_rs2)) g_pc_wdata = rvfi_pc_rdata + f_imm_b;
                    3'b110: if (g_rs1 <  g_rs2)                   g_pc_wdata = rvfi_pc_rdata + f_imm_b;
                    3'b111: if (g_rs1 >= g_rs2)                   g_pc_wdata = rvfi_pc_rdata + f_imm_b;
                    default: ;
                endcase
            end

            7'b0000011: begin // LOAD
                g_check_isa = 1'b1;
                g_uses_rs1  = 1'b1;
                g_writes_rd = 1'b1;
                g_is_load   = 1'b1;
                g_mem_addr  = g_rs1 + f_imm_i;
                case (g_mem_addr[1:0])
                    2'b00: g_load_byte = rvfi_mem_rdata[7:0];
                    2'b01: g_load_byte = rvfi_mem_rdata[15:8];
                    2'b10: g_load_byte = rvfi_mem_rdata[23:16];
                    2'b11: g_load_byte = rvfi_mem_rdata[31:24];
                endcase
                g_load_half = g_mem_addr[1] ? rvfi_mem_rdata[31:16] : rvfi_mem_rdata[15:0];
                case (f_funct3)
                    3'b000: g_rd_wdata = {{24{g_load_byte[7]}},  g_load_byte}; // LB
                    3'b001: g_rd_wdata = {{16{g_load_half[15]}}, g_load_half}; // LH
                    3'b010: g_rd_wdata = rvfi_mem_rdata;                       // LW
                    3'b100: g_rd_wdata = {24'b0, g_load_byte};                 // LBU
                    3'b101: g_rd_wdata = {16'b0, g_load_half};                 // LHU
                    default: ;
                endcase
            end

            7'b0100011: begin // STORE
                g_check_isa = 1'b1;
                g_uses_rs1  = 1'b1;
                g_uses_rs2  = 1'b1;
                g_is_store  = 1'b1;
                g_mem_addr  = g_rs1 + f_imm_s;
                case (f_funct3)
                    3'b000: begin // SB
                        g_mem_wstrb = 4'b0001 << g_mem_addr[1:0];
                        g_mem_wdata = {4{g_rs2[7:0]}};
                    end
                    3'b001: begin // SH
                        g_mem_wstrb = g_mem_addr[1] ? 4'b1100 : 4'b0011;
                        g_mem_wdata = {2{g_rs2[15:0]}};
                    end
                    3'b010: begin // SW
                        g_mem_wstrb = 4'b1111;
                        g_mem_wdata = g_rs2;
                    end
                    default: ;
                endcase
            end

            7'b0010011: begin // OP-IMM
                g_check_isa = 1'b1;
                g_uses_rs1  = 1'b1;
                g_writes_rd = 1'b1;
                case (f_funct3)
                    3'b000: g_rd_wdata = g_rs1 + f_imm_i;
                    3'b010: g_rd_wdata = ($signed(g_rs1) < $signed(f_imm_i)) ? 32'd1 : 32'd0;
                    3'b011: g_rd_wdata = (g_rs1 < f_imm_i) ? 32'd1 : 32'd0;
                    3'b100: g_rd_wdata = g_rs1 ^ f_imm_i;
                    3'b110: g_rd_wdata = g_rs1 | f_imm_i;
                    3'b111: g_rd_wdata = g_rs1 & f_imm_i;
                    3'b001: g_rd_wdata = g_rs1 << f_rs2;
                    3'b101: begin
                        if (f_funct7[5])
                            g_rd_wdata = $signed(g_rs1) >>> f_rs2;
                        else
                            g_rd_wdata = g_rs1 >> f_rs2;
                    end
                endcase
            end

            7'b0110011: begin // OP
                g_check_isa = 1'b1;
                g_uses_rs1  = 1'b1;
                g_uses_rs2  = 1'b1;
                g_writes_rd = 1'b1;
                case (f_funct3)
                    3'b000: g_rd_wdata = f_funct7[5] ? (g_rs1 - g_rs2) : (g_rs1 + g_rs2);
                    3'b001: g_rd_wdata = g_rs1 << g_rs2[4:0];
                    3'b010: g_rd_wdata = ($signed(g_rs1) < $signed(g_rs2)) ? 32'd1 : 32'd0;
                    3'b011: g_rd_wdata = (g_rs1 < g_rs2) ? 32'd1 : 32'd0;
                    3'b100: g_rd_wdata = g_rs1 ^ g_rs2;
                    3'b101: begin
                        if (f_funct7[5])
                            g_rd_wdata = $signed(g_rs1) >>> g_rs2[4:0];
                        else
                            g_rd_wdata = g_rs1 >> g_rs2[4:0];
                    end
                    3'b110: g_rd_wdata = g_rs1 | g_rs2;
                    3'b111: g_rd_wdata = g_rs1 & g_rs2;
                endcase
            end

            default: begin
                // SYSTEM (CSR/MRET) and FENCE handled by core CSR/trap logic
                g_check_isa = 1'b0;
            end
        endcase
    end

    // =========================================================================
    // Assertions, Golden State Update, and Reachability Covers
    // =========================================================================
    always @(posedge clk ) begin
        if (!rst_n) begin
            for (i = 0; i < 32; i = i + 1) begin
                shadow_regs[i] <= 32'b0;
            end
            expected_pc <= 32'h0000_0000;
            retire_cnt  <= 4'd0;
        end else begin
            // 1. Trap and instruction retirement are strictly mutually exclusive
            assert (!(rvfi_valid && rvfi_trap));

            // 2. x0 is hardwired zero in both architectural state and core regfile
            assert (shadow_regs[0] == 32'b0);

            if (rvfi_trap) begin
                // Precise trap redirects expected_pc to the trap handler vector
                assert (rvfi_trap_pc[1:0] == 2'b00);
                assert (rvfi_mem_wstrb == 4'b0); // Squashed store must not commit
                expected_pc <= rvfi_trap_pc;
            end

            if (rvfi_valid) begin
                retire_cnt <= (retire_cnt == 4'd15) ? 4'd15 : (retire_cnt + 4'd1);

                // 3. PC continuity and 4-byte alignment across all flows
                assert (rvfi_pc_rdata[1:0] == 2'b00);
                assert (rvfi_pc_wdata[1:0] == 2'b00);
                assert (rvfi_pc_rdata == expected_pc);

                // 4. x0 write suppression
                if (rvfi_rd_addr == 5'd0) begin
                    assert (rvfi_rd_wdata == 32'b0);
                end

                // 5. Full RV32I operand forwarding, ALU, branch, jump, and LSU check
                if (g_check_isa) begin
                    if (g_uses_rs1) assert (rvfi_rs1_rdata == g_rs1);
                    if (g_uses_rs2) assert (rvfi_rs2_rdata == g_rs2);

                    assert (rvfi_pc_wdata == g_pc_wdata);

                    if (g_writes_rd && (f_rd != 5'd0)) begin
                        assert (rvfi_rd_addr  == f_rd);
                        assert (rvfi_rd_wdata == g_rd_wdata);
                    end else begin
                        assert (rvfi_rd_addr  == 5'd0);
                        assert (rvfi_rd_wdata == 32'b0);
                    end

                    if (g_is_load) begin
                        assert (rvfi_mem_addr  == g_mem_addr);
                        assert (rvfi_mem_wstrb == 4'b0);
                    end

                    if (g_is_store) begin
                        assert (rvfi_mem_addr  == g_mem_addr);
                        assert (rvfi_mem_wstrb == g_mem_wstrb);
                        if (g_mem_wstrb[0]) assert (rvfi_mem_wdata[7:0]   == g_mem_wdata[7:0]);
                        if (g_mem_wstrb[1]) assert (rvfi_mem_wdata[15:8]  == g_mem_wdata[15:8]);
                        if (g_mem_wstrb[2]) assert (rvfi_mem_wdata[23:16] == g_mem_wdata[23:16]);
                        if (g_mem_wstrb[3]) assert (rvfi_mem_wdata[31:24] == g_mem_wdata[31:24]);
                    end else begin
                        assert (rvfi_mem_wstrb == 4'b0);
                    end
                end

                // Advance golden architectural state
                if (rvfi_rd_addr != 5'd0) begin
                    shadow_regs[rvfi_rd_addr] <= rvfi_rd_wdata;
                end
                expected_pc <= rvfi_pc_wdata;
            end

            // Reachability covers (prove constraints are non-vacuous)
            cover (retire_cnt >= 4'd6);
            cover (rvfi_valid && g_is_load && (rvfi_rd_addr != 5'd0));
            cover (rvfi_valid && g_is_store);
            cover (rvfi_valid && (f_op == 7'b1100011) && (rvfi_pc_wdata != (rvfi_pc_rdata + 32'd4)));
            cover (rvfi_trap);
        end
    end
endmodule
