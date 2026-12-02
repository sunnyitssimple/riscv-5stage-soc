module lsu (
    input  logic        valid_i,
    input  logic        mem_ren_i,
    input  logic        mem_wen_i,
    input  logic [1:0]  mem_size_i,
    input  logic        mem_unsigned_i,
    input  logic        trap_squash_i,

    input  logic [31:0] addr_i,
    input  logic [31:0] store_data_i,
    input  logic [31:0] mem_rdata_i,

    output logic [31:0] load_data_o,

    output logic        dmem_wen_o,
    output logic [31:0] dmem_waddr_o,
    output logic [31:0] dmem_wdata_o,
    output logic [3:0]  dmem_wstrb_o,

    output logic        load_misaligned_o,
    output logic        store_misaligned_o
);
    `include "riscv_defs.svh"

    logic [1:0]  offset;
    logic        offset_bit0;
    logic        offset_bit1;
    logic        addr_misaligned;

    logic [7:0]  sel_byte;
    logic [15:0] sel_half;
    logic        sel_byte_sign;
    logic        sel_half_sign;

    logic [7:0]  store_b;
    logic [15:0] store_h;
    logic [3:0]  raw_wstrb;

    assign offset      = addr_i[1:0];
    assign offset_bit0 = addr_i[0];
    assign offset_bit1 = addr_i[1];

    assign store_b = store_data_i[7:0];
    assign store_h = store_data_i[15:0];

    // Little-endian lane selection for loads
    assign sel_byte = (offset == 2'd0) ? mem_rdata_i[7:0]   :
                      (offset == 2'd1) ? mem_rdata_i[15:8]  :
                      (offset == 2'd2) ? mem_rdata_i[23:16] :
                                         mem_rdata_i[31:24];
    assign sel_half = offset_bit1 ? mem_rdata_i[31:16] : mem_rdata_i[15:0];

    assign sel_byte_sign = sel_byte[7];
    assign sel_half_sign = sel_half[15];

    // Alignment check (RV32I strict alignment)
    always_comb begin
        case (mem_size_i)
            MEM_BYTE: addr_misaligned = 1'b0;
            MEM_HALF: addr_misaligned = offset_bit0;
            MEM_WORD: addr_misaligned = (offset != 2'b00);
            default:  addr_misaligned = 1'b0;
        endcase
    end

    assign load_misaligned_o  = valid_i && mem_ren_i && addr_misaligned;
    assign store_misaligned_o = valid_i && mem_wen_i && addr_misaligned;

    // Load sign/zero extension
    always_comb begin
        case (mem_size_i)
            MEM_BYTE: load_data_o = mem_unsigned_i ? {24'b0, sel_byte}
                                                   : {{24{sel_byte_sign}}, sel_byte};
            MEM_HALF: load_data_o = mem_unsigned_i ? {16'b0, sel_half}
                                                   : {{16{sel_half_sign}}, sel_half};
            MEM_WORD: load_data_o = mem_rdata_i;
            default:  load_data_o = 32'b0;
        endcase
    end

    // Store lane shifting and raw byte-enable generation
    always_comb begin
        raw_wstrb    = 4'b0000;
        dmem_wdata_o = 32'b0;

        case (mem_size_i)
            MEM_BYTE: begin
                case (offset)
                    2'd0: begin raw_wstrb = 4'b0001; dmem_wdata_o = {24'b0, store_b};       end
                    2'd1: begin raw_wstrb = 4'b0010; dmem_wdata_o = {16'b0, store_b, 8'b0}; end
                    2'd2: begin raw_wstrb = 4'b0100; dmem_wdata_o = {8'b0, store_b, 16'b0}; end
                    2'd3: begin raw_wstrb = 4'b1000; dmem_wdata_o = {store_b, 24'b0};       end
                endcase
            end

            MEM_HALF: begin
                case (offset)
                    2'd0:    begin raw_wstrb = 4'b0011; dmem_wdata_o = {16'b0, store_h}; end
                    2'd2:    begin raw_wstrb = 4'b1100; dmem_wdata_o = {store_h, 16'b0}; end
                    default: begin raw_wstrb = 4'b0000; dmem_wdata_o = 32'b0;            end
                endcase
            end

            MEM_WORD: begin
                if (offset == 2'd0) begin
                    raw_wstrb    = 4'b1111;
                    dmem_wdata_o = store_data_i;
                end
            end

            default: begin
                raw_wstrb    = 4'b0000;
                dmem_wdata_o = 32'b0;
            end
        endcase
    end

    // Final write outputs gated by valid, alignment, and trap squash
    assign dmem_wen_o   = valid_i && mem_wen_i && !store_misaligned_o && !trap_squash_i;
    assign dmem_wstrb_o = dmem_wen_o ? raw_wstrb : 4'b0000;
    assign dmem_waddr_o = addr_i;
endmodule
