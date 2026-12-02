module decoder (
    input  logic [31:0] instr_i,

    output logic [4:0]  rs1_addr_o,
    output logic [4:0]  rs2_addr_o,
    output logic [4:0]  rd_addr_o,
    output logic        uses_rs1_o,
    output logic        uses_rs2_o,

    output logic [2:0]  imm_type_o,
    output logic [3:0]  alu_op_o,
    output logic [1:0]  op_a_sel_o,
    output logic        op_b_sel_o,

    output logic        reg_wen_o,
    output logic [1:0]  wb_sel_o,

    output logic        mem_ren_o,
    output logic        mem_wen_o,
    output logic [1:0]  mem_size_o,
    output logic        mem_unsigned_o,

    output logic        is_branch_o,
    output logic [2:0]  branch_op_o,
    output logic        is_jal_o,
    output logic        is_jalr_o,

    output logic        csr_en_o,
    output logic [1:0]  csr_op_o,
    output logic        csr_imm_o,

    output logic        is_ecall_o,
    output logic        is_ebreak_o,
    output logic        is_mret_o,
    output logic        is_illegal_o
);
    `include "riscv_defs.svh"

    logic [6:0] opcode;
    logic [2:0] funct3;
    logic [6:0] funct7;

    assign opcode     = instr_i[6:0];
    assign rd_addr_o  = instr_i[11:7];
    assign funct3     = instr_i[14:12];
    assign rs1_addr_o = instr_i[19:15];
    assign rs2_addr_o = instr_i[24:20];
    assign funct7     = instr_i[31:25];

    always_comb begin
        // Safe defaults (prevents latches)
        uses_rs1_o     = 1'b0;
        uses_rs2_o     = 1'b0;
        imm_type_o     = IMM_I;
        alu_op_o       = ALU_ADD;
        op_a_sel_o     = OP_A_RS1;
        op_b_sel_o     = OP_B_RS2;
        reg_wen_o      = 1'b0;
        wb_sel_o       = WB_ALU;
        mem_ren_o      = 1'b0;
        mem_wen_o      = 1'b0;
        mem_size_o     = MEM_WORD;
        mem_unsigned_o = 1'b0;
        is_branch_o    = 1'b0;
        branch_op_o    = 3'b000;
        is_jal_o       = 1'b0;
        is_jalr_o      = 1'b0;
        csr_en_o       = 1'b0;
        csr_op_o       = CSR_NONE;
        csr_imm_o      = 1'b0;
        is_ecall_o     = 1'b0;
        is_ebreak_o    = 1'b0;
        is_mret_o      = 1'b0;
        is_illegal_o   = 1'b0;

        case (opcode)
            OP_LUI: begin
                imm_type_o = IMM_U;
                alu_op_o   = ALU_PASS_B;
                op_a_sel_o = OP_A_ZERO;
                op_b_sel_o = OP_B_IMM;
                reg_wen_o  = 1'b1;
                wb_sel_o   = WB_ALU;
            end

            OP_AUIPC: begin
                imm_type_o = IMM_U;
                alu_op_o   = ALU_ADD;
                op_a_sel_o = OP_A_PC;
                op_b_sel_o = OP_B_IMM;
                reg_wen_o  = 1'b1;
                wb_sel_o   = WB_ALU;
            end

            OP_JAL: begin
                imm_type_o = IMM_J;
                is_jal_o   = 1'b1;
                reg_wen_o  = 1'b1;
                wb_sel_o   = WB_PC4;
            end

            OP_JALR: begin
                if (funct3 == 3'b000) begin
                    imm_type_o = IMM_I;
                    uses_rs1_o = 1'b1;
                    is_jalr_o  = 1'b1;
                    reg_wen_o  = 1'b1;
                    wb_sel_o   = WB_PC4;
                end else begin
                    is_illegal_o = 1'b1;
                end
            end

            OP_BRANCH: begin
                case (funct3)
                    3'b000, 3'b001, 3'b100, 3'b101, 3'b110, 3'b111: begin
                        imm_type_o  = IMM_B;
                        uses_rs1_o  = 1'b1;
                        uses_rs2_o  = 1'b1;
                        is_branch_o = 1'b1;
                        branch_op_o = funct3;
                    end
                    default: is_illegal_o = 1'b1;
                endcase
            end

            OP_LOAD: begin
                case (funct3)
                    3'b000, 3'b001, 3'b010, 3'b100, 3'b101: begin
                        imm_type_o     = IMM_I;
                        alu_op_o       = ALU_ADD;
                        op_a_sel_o     = OP_A_RS1;
                        op_b_sel_o     = OP_B_IMM;
                        uses_rs1_o     = 1'b1;
                        mem_ren_o      = 1'b1;
                        mem_size_o     = funct3[1:0];
                        mem_unsigned_o = funct3[2];
                        reg_wen_o      = 1'b1;
                        wb_sel_o       = WB_MEM;
                    end
                    default: is_illegal_o = 1'b1;
                endcase
            end

            OP_STORE: begin
                case (funct3)
                    3'b000, 3'b001, 3'b010: begin
                        imm_type_o = IMM_S;
                        alu_op_o   = ALU_ADD;
                        op_a_sel_o = OP_A_RS1;
                        op_b_sel_o = OP_B_IMM;
                        uses_rs1_o = 1'b1;
                        uses_rs2_o = 1'b1;
                        mem_wen_o  = 1'b1;
                        mem_size_o = funct3[1:0];
                    end
                    default: is_illegal_o = 1'b1;
                endcase
            end

            OP_IMM: begin
                imm_type_o = IMM_I;
                op_a_sel_o = OP_A_RS1;
                op_b_sel_o = OP_B_IMM;
                uses_rs1_o = 1'b1;
                reg_wen_o  = 1'b1;
                wb_sel_o   = WB_ALU;

                case (funct3)
                    3'b000: alu_op_o = ALU_ADD;
                    3'b010: alu_op_o = ALU_SLT;
                    3'b011: alu_op_o = ALU_SLTU;
                    3'b100: alu_op_o = ALU_XOR;
                    3'b110: alu_op_o = ALU_OR;
                    3'b111: alu_op_o = ALU_AND;
                    3'b001: begin
                        if (funct7 == 7'b0000000) alu_op_o = ALU_SLL;
                        else                      is_illegal_o = 1'b1;
                    end
                    3'b101: begin
                        if      (funct7 == 7'b0000000) alu_op_o = ALU_SRL;
                        else if (funct7 == 7'b0100000) alu_op_o = ALU_SRA;
                        else                           is_illegal_o = 1'b1;
                    end
                    default: is_illegal_o = 1'b1;
                endcase
            end

            OP_REG: begin
                op_a_sel_o = OP_A_RS1;
                op_b_sel_o = OP_B_RS2;
                uses_rs1_o = 1'b1;
                uses_rs2_o = 1'b1;
                reg_wen_o  = 1'b1;
                wb_sel_o   = WB_ALU;

                case (funct3)
                    3'b000: begin
                        if      (funct7 == 7'b0000000) alu_op_o = ALU_ADD;
                        else if (funct7 == 7'b0100000) alu_op_o = ALU_SUB;
                        else                           is_illegal_o = 1'b1;
                    end
                    3'b001: begin
                        if (funct7 == 7'b0000000) alu_op_o = ALU_SLL;
                        else                      is_illegal_o = 1'b1;
                    end
                    3'b010: begin
                        if (funct7 == 7'b0000000) alu_op_o = ALU_SLT;
                        else                      is_illegal_o = 1'b1;
                    end
                    3'b011: begin
                        if (funct7 == 7'b0000000) alu_op_o = ALU_SLTU;
                        else                      is_illegal_o = 1'b1;
                    end
                    3'b100: begin
                        if (funct7 == 7'b0000000) alu_op_o = ALU_XOR;
                        else                      is_illegal_o = 1'b1;
                    end
                    3'b101: begin
                        if      (funct7 == 7'b0000000) alu_op_o = ALU_SRL;
                        else if (funct7 == 7'b0100000) alu_op_o = ALU_SRA;
                        else                           is_illegal_o = 1'b1;
                    end
                    3'b110: begin
                        if (funct7 == 7'b0000000) alu_op_o = ALU_OR;
                        else                      is_illegal_o = 1'b1;
                    end
                    3'b111: begin
                        if (funct7 == 7'b0000000) alu_op_o = ALU_AND;
                        else                      is_illegal_o = 1'b1;
                    end
                    default: is_illegal_o = 1'b1;
                endcase
            end

            OP_FENCE: begin
                // FENCE (funct3 == 000) is implemented as a NOP; FENCE.I is illegal.
                if (funct3 != 3'b000) begin
                    is_illegal_o = 1'b1;
                end
            end

            OP_SYSTEM: begin
                case (funct3)
                    3'b000: begin
                        case (instr_i)
                            32'h0000_0073: is_ecall_o  = 1'b1;
                            32'h0010_0073: is_ebreak_o = 1'b1;
                            32'h3020_0073: is_mret_o   = 1'b1;
                            32'h1050_0073: ; // WFI treated as NOP
                            default:       is_illegal_o = 1'b1;
                        endcase
                    end
                    3'b001, 3'b010, 3'b011: begin
                        uses_rs1_o = 1'b1;
                        csr_en_o   = 1'b1;
                        csr_op_o   = funct3[1:0];
                        csr_imm_o  = 1'b0;
                        reg_wen_o  = 1'b1;
                        wb_sel_o   = WB_CSR;
                    end
                    3'b101, 3'b110, 3'b111: begin
                        imm_type_o = IMM_Z;
                        csr_en_o   = 1'b1;
                        csr_op_o   = funct3[1:0];
                        csr_imm_o  = 1'b1;
                        reg_wen_o  = 1'b1;
                        wb_sel_o   = WB_CSR;
                    end
                    default: is_illegal_o = 1'b1;
                endcase
            end

            default: begin
                is_illegal_o = 1'b1;
            end
        endcase

        // Guarantee an illegal instruction never asserts side-effect enables
        if (is_illegal_o) begin
            uses_rs1_o     = 1'b0;
            uses_rs2_o     = 1'b0;
            imm_type_o     = IMM_I;
            alu_op_o       = ALU_ADD;
            op_a_sel_o     = OP_A_RS1;
            op_b_sel_o     = OP_B_RS2;
            reg_wen_o      = 1'b0;
            wb_sel_o       = WB_ALU;
            mem_ren_o      = 1'b0;
            mem_wen_o      = 1'b0;
            mem_size_o     = MEM_WORD;
            mem_unsigned_o = 1'b0;
            is_branch_o    = 1'b0;
            branch_op_o    = 3'b000;
            is_jal_o       = 1'b0;
            is_jalr_o      = 1'b0;
            csr_en_o       = 1'b0;
            csr_op_o       = CSR_NONE;
            csr_imm_o      = 1'b0;
            is_ecall_o     = 1'b0;
            is_ebreak_o    = 1'b0;
            is_mret_o      = 1'b0;
        end
    end
endmodule
