module hazard_unit (
    // ID-stage consumer info (for load-use detection)
    input  logic       id_valid_i,
    input  logic [4:0] id_rs1_addr_i,
    input  logic [4:0] id_rs2_addr_i,
    input  logic       id_uses_rs1_i,
    input  logic       id_uses_rs2_i,

    // EX-stage producer info (load in EX)
    input  logic       ex_valid_i,
    input  logic       ex_mem_ren_i,
    input  logic [4:0] ex_rd_addr_i,

    // Hazard & redirect triggers (ordered by priority)
    input  logic       trap_flush_i,   // Priority 1: interrupt or exception in MEM (CP2)
    input  logic       mret_flush_i,   // Priority 2: mret in MEM (CP2)
    input  logic       ex_redirect_i,  // Priority 3: taken branch or jump in EX
    input  logic       las_hazard_i,   // Priority 4: load in EX & store in MEM to same word

    // Pipeline control outputs
    output logic       stall_pc_o,
    output logic       stall_if_id_o,
    output logic       stall_id_ex_o,
    output logic       flush_if_id_o,
    output logic       flush_id_ex_o,
    output logic       flush_ex_mem_o
);
    logic load_use_match;
    logic load_use_stall;

    assign load_use_match = (id_uses_rs1_i && (id_rs1_addr_i == ex_rd_addr_i)) ||
                            (id_uses_rs2_i && (id_rs2_addr_i == ex_rd_addr_i));

    assign load_use_stall = id_valid_i && ex_valid_i && ex_mem_ren_i &&
                            (ex_rd_addr_i != 5'd0) && load_use_match;

    always_comb begin
        stall_pc_o     = 1'b0;
        stall_if_id_o  = 1'b0;
        stall_id_ex_o  = 1'b0;
        flush_if_id_o  = 1'b0;
        flush_id_ex_o  = 1'b0;
        flush_ex_mem_o = 1'b0;

        if (trap_flush_i || mret_flush_i) begin
            // Priorities 1 & 2: flush all younger stages behind MEM, override all stalls
            flush_if_id_o  = 1'b1;
            flush_id_ex_o  = 1'b1;
            flush_ex_mem_o = 1'b1;
        end else if (ex_redirect_i) begin
            // Priority 3: taken branch/jump in EX flushes IF/ID and ID/EX
            flush_if_id_o  = 1'b1;
            flush_id_ex_o  = 1'b1;
        end else if (las_hazard_i) begin
            // Priority 4: hold IF, ID, EX for 1 cycle and inject bubble into EX/MEM
            stall_pc_o     = 1'b1;
            stall_if_id_o  = 1'b1;
            stall_id_ex_o  = 1'b1;
            flush_ex_mem_o = 1'b1;
        end else if (load_use_stall) begin
            // Priority 5: hold PC and IF/ID for 1 cycle and inject bubble into ID/EX
            stall_pc_o     = 1'b1;
            stall_if_id_o  = 1'b1;
            flush_id_ex_o  = 1'b1;
        end
    end
endmodule
