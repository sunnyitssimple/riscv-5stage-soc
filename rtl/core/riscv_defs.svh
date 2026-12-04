// Shared RISC-V RV32I + Zicsr control constants.
// Included inside module bodies (no include guard) for full Icarus/Verilator/Vivado compatibility.

/* verilator lint_off UNUSEDPARAM */

// Major Opcodes (instr[6:0])
localparam logic [6:0] OP_LUI    = 7'b0110111;
localparam logic [6:0] OP_AUIPC  = 7'b0010111;
localparam logic [6:0] OP_JAL    = 7'b1101111;
localparam logic [6:0] OP_JALR   = 7'b1100111;
localparam logic [6:0] OP_BRANCH = 7'b1100011;
localparam logic [6:0] OP_LOAD   = 7'b0000011;
localparam logic [6:0] OP_STORE  = 7'b0100011;
localparam logic [6:0] OP_IMM    = 7'b0010011;
localparam logic [6:0] OP_REG    = 7'b0110011;
localparam logic [6:0] OP_FENCE  = 7'b0001111;
localparam logic [6:0] OP_SYSTEM = 7'b1110011;

// Immediate Format Select
localparam logic [2:0] IMM_I = 3'd0;
localparam logic [2:0] IMM_S = 3'd1;
localparam logic [2:0] IMM_B = 3'd2;
localparam logic [2:0] IMM_U = 3'd3;
localparam logic [2:0] IMM_J = 3'd4;
localparam logic [2:0] IMM_Z = 3'd5; // 5-bit zero-extended CSR immediate (instr[19:15])

// ALU Operations
localparam logic [3:0] ALU_ADD    = 4'd0;
localparam logic [3:0] ALU_SUB    = 4'd1;
localparam logic [3:0] ALU_AND    = 4'd2;
localparam logic [3:0] ALU_OR     = 4'd3;
localparam logic [3:0] ALU_XOR    = 4'd4;
localparam logic [3:0] ALU_SLL    = 4'd5;
localparam logic [3:0] ALU_SRL    = 4'd6;
localparam logic [3:0] ALU_SRA    = 4'd7;
localparam logic [3:0] ALU_SLT    = 4'd8;
localparam logic [3:0] ALU_SLTU   = 4'd9;
localparam logic [3:0] ALU_PASS_B = 4'd10; // Used by LUI

// ALU Operand A Select
localparam logic [1:0] OP_A_RS1  = 2'd0;
localparam logic [1:0] OP_A_PC   = 2'd1; // Used by AUIPC
localparam logic [1:0] OP_A_ZERO = 2'd2;

// ALU Operand B Select
localparam logic OP_B_RS2 = 1'b0;
localparam logic OP_B_IMM = 1'b1;

// Write-Back Data Source Select
localparam logic [1:0] WB_ALU = 2'd0;
localparam logic [1:0] WB_MEM = 2'd1;
localparam logic [1:0] WB_PC4 = 2'd2;
localparam logic [1:0] WB_CSR = 2'd3;

// Load / Store Access Size
localparam logic [1:0] MEM_BYTE = 2'd0;
localparam logic [1:0] MEM_HALF = 2'd1;
localparam logic [1:0] MEM_WORD = 2'd2;

// CSR Operation (matches funct3[1:0])
localparam logic [1:0] CSR_NONE = 2'd0;
localparam logic [1:0] CSR_RW   = 2'd1;
localparam logic [1:0] CSR_RS   = 2'd2;
localparam logic [1:0] CSR_RC   = 2'd3;

// EX-Stage Forwarding Select
localparam logic [1:0] FWD_NONE = 2'd0;
localparam logic [1:0] FWD_MEM  = 2'd1;
localparam logic [1:0] FWD_WB   = 2'd2;

// Machine-Mode CSR Addresses (Section 2.7)
localparam logic [11:0] CSR_MSTATUS   = 12'h300;
localparam logic [11:0] CSR_MISA      = 12'h301;
localparam logic [11:0] CSR_MIE       = 12'h304;
localparam logic [11:0] CSR_MTVEC     = 12'h305;
localparam logic [11:0] CSR_MSCRATCH  = 12'h340;
localparam logic [11:0] CSR_MEPC      = 12'h341;
localparam logic [11:0] CSR_MCAUSE    = 12'h342;
localparam logic [11:0] CSR_MTVAL     = 12'h343;
localparam logic [11:0] CSR_MIP       = 12'h344;
localparam logic [11:0] CSR_MCYCLE    = 12'hB00;
localparam logic [11:0] CSR_MINSTRET  = 12'hB02;
localparam logic [11:0] CSR_MCYCLEH   = 12'hB80;
localparam logic [11:0] CSR_MINSTRETH = 12'hB82;
localparam logic [11:0] CSR_MVENDORID = 12'hF11;
localparam logic [11:0] CSR_MARCHID   = 12'hF12;
localparam logic [11:0] CSR_MIMPID    = 12'hF13;
localparam logic [11:0] CSR_MHARTID   = 12'hF14;

// Machine-Mode Trap Causes (mcause)
localparam logic [31:0] CAUSE_INST_MISALIGNED  = 32'd0;
localparam logic [31:0] CAUSE_ILLEGAL_INSTR    = 32'd2;
localparam logic [31:0] CAUSE_BREAKPOINT       = 32'd3;
localparam logic [31:0] CAUSE_LOAD_MISALIGNED  = 32'd4;
localparam logic [31:0] CAUSE_STORE_MISALIGNED = 32'd6;
localparam logic [31:0] CAUSE_ECALL_M          = 32'd11;
localparam logic [31:0] CAUSE_IRQ_MTIMER       = 32'h8000_0007;

/* verilator lint_on UNUSEDPARAM */
