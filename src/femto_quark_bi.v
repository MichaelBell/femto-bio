/*******************************************************************/
// FemtoRV32, a collection of minimalistic RISC-V RV32 cores.
// This version: The "Quark", the most elementary version of FemtoRV32.
//             A single VERILOG file, compact & understandable code.
//             (200 lines of code, 400 lines counting comments)
//
// Instruction set: RV32I + RDCYCLES
//
// Parameters:
//  Reset address can be defined using RESET_ADDR (default is 0).
//
//  The ADDR_WIDTH parameter lets you define the width of the internal
//  address bus (and address computation logic).
//
// Macros:
//    optionally one may define NRV_IS_IO_ADDR(addr), that is supposed to:
//              evaluate to 1 if addr is in mapped IO space,
//              evaluate to 0 otherwise
//    (additional wait states are used when in IO space).
//    If left undefined, wait states are always used.
//
//    NRV_COUNTER_WIDTH may be defined to reduce the number of bits used
//    by the ticks counter. If not defined, a 32-bits counter is generated.
//    (reducing its width may be useful for space-constrained designs).
//
// Bruno Levy, Matthias Koch, 2020-2021
// Modifications: Michael Bell 2023-2026
// SPDX-License-Identifier: BSD-3-Clause
/*******************************************************************/

`default_nettype none

// Firmware generation flags for this processor
`define NRV_ARCH     "rv32i"
`define NRV_ABI      "ilp32"
`define NRV_OPTIMIZE "-Os"

// Keep the original module name in the BIO-specific source file.
/* verilator lint_off DECLFILENAME */
module FemtoRV32 #(parameter PC_WIDTH=11) (
/* verilator lint_on DECLFILENAME */
   input         clk,
   input         resetn,     // set to 0 to reset the processor

   output [31:0] mem_addr,  // address bus
   output [31:0] mem_wdata, // data to be written
   output        mem_wstrb, // active to initiate a memory write
   output  [3:0] mem_mask,  // read/write mask for the 4 bytes of each word
   output        mem_half,  // active for 8 or 16-bit read/writes

   input  [31:0] mem_rdata, // input lines for both data and instr
   output        mem_rstrb, // active to initiate memory read
   output        mem_rinstr, // active to indicate instruction fetch
   input         mem_rbusy, // asserted if memory is busy reading value
   input         mem_wbusy, // asserted if memory is busy writing value

   output  [4:0] rd_id,      // Destination register for access to x16+
   output [31:0] rd_wdata,   // Data to be written to the destination register
   output  [4:0] rs1_id,     // Source register 1 for access to x16+
   output  [4:0] rs2_id,     // Source register 2 for access to x16+
   input  [31:0] rs1_rdata,  // Data returned for source register 1
   input  [31:0] rs2_rdata,  // Data returned for source register 2
   output        rd_write,   // asserted if the destination register is being written
   output        rs1_read,   // asserted if source register 1 is being read
   output        rs2_read,   // asserted if source register 2 is being read
   input         reg_wbusy,  // asserted while register write should block
   input         reg_rbusy   // asserted while register read should block

);

   parameter RESET_ADDR       = 0;
   parameter ADDR_WIDTH       = 32;

   localparam FETCH_INSTR_bit     = 0;
   localparam WAIT_INSTR_bit      = 1;
   localparam EXECUTE_bit         = 2;
   localparam WAIT_ALU_OR_MEM_bit = 3;
   localparam NB_STATES           = 4;

   localparam FETCH_INSTR     = 1 << FETCH_INSTR_bit;
   localparam WAIT_INSTR      = 1 << WAIT_INSTR_bit;
   localparam EXECUTE         = 1 << EXECUTE_bit;
   localparam WAIT_ALU_OR_MEM = 1 << WAIT_ALU_OR_MEM_bit;

   (* onehot *)
   reg [NB_STATES-1:0] state;

   /***************************************************************************/
   // Instruction decoding.
   /***************************************************************************/

   reg [31:2] instr; // Latched instruction. RV32I ignores bits 0 and 1 here.

   // Extracts rd,rs1,rs2,funct3,imm and opcode from instruction.
   // Reference: Table page 104 of:
   // https://content.riscv.org/wp-content/uploads/2017/05/riscv-spec-v2.2.pdf

   // The destination register
   assign rd_id = instr[11:7];
   assign rs1_id = mem_rdata[19:15];
   assign rs2_id = mem_rdata[24:20];

   // The ALU function, decoded in 1-hot form (doing so reduces LUT count)
   // It is used as follows: funct3Is[val] <=> funct3 == val
   (* onehot *)
   wire [7:0] funct3Is = 8'b00000001 << instr[14:12];

   // The five immediate formats, see RiscV reference (link above), Fig. 2.4 p. 12
   wire [31:0] Uimm = {    instr[31],   instr[30:12], {12{1'b0}}};
   wire [31:0] Iimm = {{21{instr[31]}}, instr[30:20]};
   /* verilator lint_off UNUSED */ // MSBs of SBJimms are not used by addr adder.
   wire [31:0] Simm = {{21{instr[31]}}, instr[30:25],instr[11:7]};
   wire [31:0] Bimm = {{20{instr[31]}}, instr[7],instr[30:25],instr[11:8],1'b0};
   wire [31:0] Jimm = {{12{instr[31]}}, instr[19:12],instr[20],instr[30:21],1'b0};
   /* verilator lint_on UNUSED */

   // Base RISC-V (RV32I) has only 10 different instructions !
   wire isLoad    =  (instr[6:2] == 5'b00000); // rd <- mem[rs1+Iimm]
   wire isALUimm  =  (instr[6:2] == 5'b00100); // rd <- rs1 OP Iimm
   wire isAUIPC   =  (instr[6:2] == 5'b00101); // rd <- PC + Uimm
   wire isStore   =  (instr[6:2] == 5'b01000); // mem[rs1+Simm] <- rs2
   wire isALUreg  =  (instr[6:2] == 5'b01100); // rd <- rs1 OP rs2
   wire isLUI     =  (instr[6:2] == 5'b01101); // rd <- Uimm
   wire isBranch  =  (instr[6:2] == 5'b11000); // if(rs1 OP rs2) PC<-PC+Bimm
   wire isJALR    =  (instr[6:2] == 5'b11001); // rd <- PC+4; PC<-rs1+Iimm
   wire isJAL     =  (instr[6:2] == 5'b11011); // rd <- PC+4; PC<-PC+Jimm

   wire isALU = isALUimm | isALUreg;
   wire isMem = isLoad | isStore;

   /***************************************************************************/
   // The register file.
   /***************************************************************************/

   reg [31:0] rs1;
   reg [31:0] rs2;

   wire [31:0] rs1_reg_data;
   wire [31:0] rs2_reg_data;

   // Register write-back enable.
   wire writeBack = ~(isBranch | isStore) &
                    (state[EXECUTE_bit] | state[WAIT_ALU_OR_MEM_bit]);

   femto_reg_file i_reg_file (
       .clk(clk),
       .rst_n(resetn),
       .rs1_id(rs1_id[3:0]),
       .rs2_id(rs2_id[3:0]),
       .rd_id(rd_id[3:0]),
       .rd_wdata(rd_wdata),
       .we(writeBack & ~rd_id[4]),
       .rs1(rs1_reg_data),
       .rs2(rs2_reg_data)
   );

   /***************************************************************************/
   // The ALU. Does operations and tests combinatorially, except shifts.
   /***************************************************************************/

   // First ALU source, always rs1
   wire [31:0] aluIn1 = rs1;

   // Second ALU source, depends on opcode:
   //    ALUreg, Branch:     rs2
   //    ALUimm, Load, JALR: Iimm
   wire [31:0] aluIn2 = isStore  ? Simm :
                        isALUreg | isBranch ? rs2 : Iimm;

   // The adder is used for both ALU and address generation.
   wire aluSubtract = (isALUreg & instr[30]) |         // Subtract/ANDN/ORN/XORN
                      (isALU & ~instr[14] & instr[13]) | isBranch;  // Uses LT/LTU/EQ

   wire [32:0] aluExtIn2 = {1'b0, aluIn2};
   wire [32:0] aluInvIn2 = aluSubtract ? ~aluExtIn2 : aluExtIn2;
   wire [32:0] aluResult = {1'b0, aluIn1} + aluInvIn2 + {32'd0, aluSubtract};
   wire [31:0] aluPlus = aluResult[31:0];

   // Use a single 33 bits subtract to do subtraction and all comparisons
   // (trick borrowed from swapforth/J1)
   wire [32:0] aluMinus = aluResult;
   wire        LT  = (aluIn1[31] ^ aluIn2[31]) ? aluIn1[31] : aluMinus[32];
   wire        LTU = aluMinus[32];
   wire        EQ  = (aluMinus[31:0] == 0);

   /***************************************************************************/

   // Use the same shifter both for left and right shifts by
   // applying bit reversal
   wire [31:0] bit_rev = 
     {aluIn1[ 0], aluIn1[ 1], aluIn1[ 2], aluIn1[ 3], aluIn1[ 4], aluIn1[ 5],
      aluIn1[ 6], aluIn1[ 7], aluIn1[ 8], aluIn1[ 9], aluIn1[10], aluIn1[11],
      aluIn1[12], aluIn1[13], aluIn1[14], aluIn1[15], aluIn1[16], aluIn1[17],
      aluIn1[18], aluIn1[19], aluIn1[20], aluIn1[21], aluIn1[22], aluIn1[23],
      aluIn1[24], aluIn1[25], aluIn1[26], aluIn1[27], aluIn1[28], aluIn1[29],
      aluIn1[30], aluIn1[31]};

   wire [31:0] shifter_in = funct3Is[1] ? bit_rev : aluIn1;

   // Rotate support
   wire [30:0] shifter_in_hi = instr[29] ? shifter_in[30:0] :
                               {31{instr[30] & aluIn1[31]}};

   /* verilator lint_off WIDTH */
   wire [31:0] shifter = {shifter_in_hi, shifter_in} >> aluIn2[4:0];
   /* verilator lint_on WIDTH */

   wire [31:0] leftshift = {
     shifter[ 0], shifter[ 1], shifter[ 2], shifter[ 3], shifter[ 4],
     shifter[ 5], shifter[ 6], shifter[ 7], shifter[ 8], shifter[ 9],
     shifter[10], shifter[11], shifter[12], shifter[13], shifter[14],
     shifter[15], shifter[16], shifter[17], shifter[18], shifter[19],
     shifter[20], shifter[21], shifter[22], shifter[23], shifter[24],
     shifter[25], shifter[26], shifter[27], shifter[28], shifter[29],
     shifter[30], shifter[31]};

   wire [31:0] byte_rev = 
     {aluIn1[ 7], aluIn1[ 6], aluIn1[ 5], aluIn1[ 4], aluIn1[ 3], aluIn1[ 2],
      aluIn1[ 1], aluIn1[ 0], aluIn1[15], aluIn1[14], aluIn1[13], aluIn1[12],
      aluIn1[11], aluIn1[10], aluIn1[ 9], aluIn1[ 8], aluIn1[23], aluIn1[22],
      aluIn1[21], aluIn1[20], aluIn1[19], aluIn1[18], aluIn1[17], aluIn1[16],
      aluIn1[31], aluIn1[30], aluIn1[29], aluIn1[28], aluIn1[27], aluIn1[26],
      aluIn1[25], aluIn1[24]};

   wire [31:0] bit_rev_in_bytes =
     {aluIn1[24], aluIn1[25], aluIn1[26], aluIn1[27], aluIn1[28], aluIn1[29],
      aluIn1[30], aluIn1[31], aluIn1[16], aluIn1[17], aluIn1[18], aluIn1[19],
      aluIn1[20], aluIn1[21], aluIn1[22], aluIn1[23], aluIn1[ 8], aluIn1[ 9],
      aluIn1[10], aluIn1[11], aluIn1[12], aluIn1[13], aluIn1[14], aluIn1[15],
      aluIn1[ 0], aluIn1[ 1], aluIn1[ 2], aluIn1[ 3], aluIn1[ 4], aluIn1[ 5],
      aluIn1[ 6], aluIn1[ 7]};

   wire [31:0] rev = (instr[23] & ~instr[20]) ? byte_rev :
                     (~instr[23] & instr[20]) ? bit_rev_in_bytes : bit_rev;
   wire use_rev = (isALUimm & instr[27]) | funct3Is[1];

   /***************************************************************************/

   reg [31:0] unzip;
   reg [31:0] zip;
   wire is_pack = isALUreg & instr[27];
   wire is_zip = isALUimm & (instr[27] & ~instr[29]);

   integer i;
   always @(*) begin
      for (i = 0; i < 16; i = i + 1)
         zip[i*2 +: 2] = {aluIn1[i + 16], aluIn1[i]};
   end

   always @(*) begin
      for (i = 0; i < 16; i = i + 1) begin
         unzip[i] = aluIn1[2*i];
         unzip[i+16] = aluIn1[2*i+1];
      end
   end

   /***************************************************************************/

   // Notes:
   // - instr[30] is 1 for SUB and 0 for ADD
   // - for SUB, need to test also instr[5] to discriminate ADDI:
   //    (1 for ADD/SUB, 0 for ADDI, and Iimm used by ADDI overlaps bit 30 !)
   // - instr[30] is 1 for SRA (do sign extension) and 0 for SRL

   reg [31:0] aluOut;
   always @(*) begin
      (* parallel_case *)
      case(1'b1)
      funct3Is[0]: aluOut = aluResult[31:0];
      funct3Is[1]: aluOut = is_zip ? zip : leftshift;
      funct3Is[2]: aluOut = {31'b0, LT};
      funct3Is[3]: aluOut = {31'b0, LTU};
      funct3Is[4]: aluOut = is_pack ? {aluIn2[15:0], aluIn1[15:0]} : aluIn1 ^ aluInvIn2[31:0];
      funct3Is[5]: aluOut = is_zip ? unzip : 
                            use_rev ? rev : shifter;
      funct3Is[6]: aluOut = aluIn1 | aluInvIn2[31:0];
      funct3Is[7]: aluOut = is_pack ? {16'b0, aluIn2[7:0], aluIn1[7:0]} : aluIn1 & aluInvIn2[31:0];
      default: aluOut = aluResult[31:0];
      endcase
   end

   /***************************************************************************/
   // The predicate for conditional branches.
   /***************************************************************************/

   wire predicate =
        funct3Is[0] &  EQ  | // BEQ
        funct3Is[1] & !EQ  | // BNE
        funct3Is[4] &  LT  | // BLT
        funct3Is[5] & !LT  | // BGE
        funct3Is[6] &  LTU | // BLTU
        funct3Is[7] & !LTU ; // BGEU

   /***************************************************************************/
   // Program counter and branch target computation.
   /***************************************************************************/

   reg  [PC_WIDTH-1:0] PC;   // The program counter.

`ifdef SIM
   wire [31:0] debug_instr = {instr, 2'b11};
`endif

   /* verilator lint_off WIDTH */
   wire [PC_WIDTH-1:0] PCplus4 = {PC[PC_WIDTH-1:2] + 30'd1, 2'b00};

   // Branch address comes from the adder, adder must be full width for AUIPC
   wire [31:0] PCplusImm = PC + ( instr[3] ? Jimm :
                                  instr[4] ? Uimm :
                                             Bimm );

   // Destination of load/store comes from the adder
   wire [ADDR_WIDTH-1:0] loadstore_addr = aluPlus[ADDR_WIDTH-1:0];

   wire jumpToPCplusImm = isJAL | isJALR | (isBranch & predicate);
   wire [PC_WIDTH-1:0] PC_new =
      isJALR           ? {aluPlus[PC_WIDTH-1:2],2'b00} :  // Force restrict PC to be a multiple of 4
      jumpToPCplusImm  ? {PCplusImm[PC_WIDTH-1:2],2'b00} :
                         PCplus4;

   // An early instruction fetch keeps its target address while writeback stalls.
   wire fetch_at_pc = state[WAIT_INSTR_bit] | state[FETCH_INSTR_bit];
   wire fetch_at_next_pc = (state[EXECUTE_bit] | state[WAIT_ALU_OR_MEM_bit]) & !isMem;
   assign mem_addr = fetch_at_pc ? PC : fetch_at_next_pc ? PC_new : loadstore_addr;
   /* verilator lint_on WIDTH */


   /***************************************************************************/
   // LOAD/STORE
   /***************************************************************************/

   // All memory accesses are aligned on 32 bits boundary. For this
   // reason, we need some circuitry that does unaligned halfword
   // and byte load/store, based on:
   // - funct3[1:0]:  00->byte 01->halfword 10->word
   // - mem_addr[1:0]: indicates which byte/halfword is accessed

   wire mem_byteAccess     = instr[13:12] == 2'b00; // funct3[1:0] == 2'b00;
   wire mem_halfwordAccess = instr[13:12] == 2'b01; // funct3[1:0] == 2'b01;

   // LOAD, in addition to funct3[1:0], LOAD depends on:
   // - funct3[2] (instr[14]): 0->do sign expansion   1->no sign expansion

   wire [15:0] LOAD_halfword =
	       loadstore_addr[1] ? mem_rdata[31:16] : mem_rdata[15:0];

   wire  [7:0] LOAD_byte =
	       loadstore_addr[0] ? LOAD_halfword[15:8] : LOAD_halfword[7:0];

   wire LOAD_sign =
	!instr[14] & (mem_byteAccess ? LOAD_byte[7] : LOAD_halfword[15]);

   wire [31:0] LOAD_data =
         mem_byteAccess ? {{24{LOAD_sign}},     LOAD_byte} :
     mem_halfwordAccess ? {{16{LOAD_sign}}, LOAD_halfword} :
                          mem_rdata ;

   // STORE

   assign mem_wdata[ 7: 0] = rs2[7:0];
   assign mem_wdata[15: 8] = loadstore_addr[0] ? rs2[7:0]  : rs2[15: 8];
   assign mem_wdata[23:16] = loadstore_addr[1] ? rs2[7:0]  : rs2[23:16];
   assign mem_wdata[31:24] = loadstore_addr[0] ? rs2[7:0]  :
			     loadstore_addr[1] ? rs2[15:8] : rs2[31:24];

   // The memory mask:
   //    1111                     if writing a word
   //    0011 or 1100             if writing a halfword
   //                                (depending on loadstore_addr[1])
   //    0001, 0010, 0100 or 1000 if writing a byte
   //                                (depending on loadstore_addr[1:0])

   wire [3:0] loadstore_mask =
	      mem_byteAccess      ?
	            (loadstore_addr[1] ?
		          (loadstore_addr[0] ? 4'b1000 : 4'b0100) :
		          (loadstore_addr[0] ? 4'b0010 : 4'b0001)
                    ) :
	      mem_halfwordAccess ?
	            (loadstore_addr[1] ? 4'b1100 : 4'b0011) :
              4'b1111;

   /*************************************************************************/
   // The value written back to the register file.
   /*************************************************************************/

   reg was_rd_write;
   wire high_reg_load = isLoad & rd_id[4];
   wire use_saved_load = high_reg_load && was_rd_write;
   assign rd_wdata  =
      (isLUI               ? Uimm       : 32'b0) |  // LUI
      (isALU               ? aluOut     : 32'b0) |  // ALUreg, ALUimm
      (isAUIPC             ? PCplusImm  : 32'b0) |  // AUIPC
      (isJALR   | isJAL    ? {{(32-PC_WIDTH){1'b0}}, PCplus4} : 32'b0) | // JAL, JALR
      (isLoad && !use_saved_load ? LOAD_data : 32'b0) |
      (use_saved_load            ? rs2       : 32'b0);

   /*************************************************************************/
   // The state machine.
   /*************************************************************************/

   // The signals (internal and external) that are determined
   // combinatorially from state and other signals.

   // The memory transaction activate signals.
   assign mem_rstrb = (state[EXECUTE_bit] & ~isStore) | state[FETCH_INSTR_bit];
   assign mem_rinstr = fetch_at_pc | fetch_at_next_pc;
   assign mem_wstrb = state[EXECUTE_bit] & isStore;

   // The mask for memory.
   wire isActiveMem = ((state[EXECUTE_bit] | state[WAIT_ALU_OR_MEM_bit]) && isMem);
   assign mem_mask = {4{~isActiveMem}} | loadstore_mask;
   assign mem_half = isActiveMem & !instr[13];

`ifdef NRV_IS_IO_ADDR
   wire needToWait = isLoad | (isStore & `NRV_IS_IO_ADDR(mem_addr)) | reg_wbusy;
`else
   wire needToWait = isMem | reg_wbusy;
`endif

   wire rs1_read_reqd = state[WAIT_INSTR_bit] & !mem_rbusy & rs1_id[4] & !(mem_rdata[2] & mem_rdata[4:3] != 2'b00); // !(AUIPC, LUI, JAL)
   wire rs2_read_reqd = state[WAIT_INSTR_bit] & !mem_rbusy & rs2_id[4] & mem_rdata[5] & mem_rdata[3:2] == 2'b00; // Store, ALUreg, Branch
   // High-register loads issue one write request once the RAM response is valid.
   wire rd_write_reqd = writeBack & rd_id[4] &
                        (!high_reg_load | (state[WAIT_ALU_OR_MEM_bit] & (!mem_rbusy | was_rd_write)));

   reg was_rs1_read;
   reg was_rs2_read;
   always @(posedge clk) begin
      if(!resetn) begin
         was_rs1_read <= 1'b0;
         was_rs2_read <= 1'b0;
         was_rd_write <= 1'b0;
      end else begin
         was_rs1_read <= rs1_read_reqd;
         was_rs2_read <= rs2_read_reqd;
         was_rd_write <= rd_write_reqd;
      end
   end

   assign rs1_read = rs1_read_reqd & ~was_rs1_read;
   assign rs2_read = rs2_read_reqd & ~was_rs2_read;
   assign rd_write = rd_write_reqd & ~was_rd_write;

   // Reuse rs2 to hold a load result across a high-register write stall.
   wire read_operands = state[WAIT_INSTR_bit] & !mem_rbusy & !reg_rbusy;
   wire save_load = high_reg_load & rd_write;
   always @(posedge clk) begin
      if (resetn && (read_operands || save_load))
         rs2 <= ({32{read_operands & rs2_id[4]}} & rs2_rdata) |
                ({32{read_operands & !rs2_id[4]}} & rs2_reg_data) |
                ({32{save_load}} & LOAD_data);
   end

   always @(posedge clk) begin
      if(!resetn) begin
         state      <= WAIT_ALU_OR_MEM; // Just waiting for !mem_wbusy
         PC         <= RESET_ADDR[PC_WIDTH-1:0];
         instr      <= 30'b01000;  // Dummy store to force transition through FETCH_INSTR
      end else begin

      // See note [1] at the end of this file.
      (* parallel_case *)
      case(1'b1)

         state[WAIT_INSTR_bit]: begin
            if (read_operands) begin
               rs1 <= rs1_id[4] ? rs1_rdata : rs1_reg_data;
               instr <= mem_rdata[31:2]; // Bits 0 and 1 are ignored (see
               state <= EXECUTE;         // also the declaration of instr).
            end
         end

         state[EXECUTE_bit]: begin
            // Keep the instruction PC available for stalled AUIPC and jump writeback.
            if (isMem || !needToWait) PC <= PC_new;
            state <= needToWait ? WAIT_ALU_OR_MEM : WAIT_INSTR;
         end

         state[WAIT_ALU_OR_MEM_bit]: begin
            if(!mem_rbusy & !mem_wbusy & !reg_wbusy) begin
               if (isMem) state <= FETCH_INSTR;
               else begin
                  PC <= PC_new;
                  state <= WAIT_INSTR;
               end
            end
         end

         default: begin // FETCH_INSTR
            state <= WAIT_INSTR;
         end

      endcase
      end
   end

endmodule

/*****************************************************************************/
// Notes:
//
// [1] About the "reverse case" statement, also used in Claire Wolf's picorv32:
// It is just a cleaner way of writing a series of cascaded if() statements,
// To understand it, think about the case statement *in general* as follows:
// case (expr)
//       val_1: statement_1
//       val_2: statement_2
//   ... val_n: statement_n
// endcase
// The first statement_i such that expr == val_i is executed.
// Now if expr is 1'b1:
// case (1'b1)
//       cond_1: statement_1
//       cond_2: statement_2
//   ... cond_n: statement_n
// endcase
// It is *exactly the same thing*, the first statement_i such that
// expr == cond_i is executed (that is, such that 1'b1 == cond_i,
// in other words, such that cond_i is true)
// More on this:
//     https://stackoverflow.com/questions/15418636/case-statement-in-verilog
//
// [2] state uses 1-hot encoding (at any time, state has only one bit set to 1).
// It uses a larger number of bits (one bit per state), but often results in
// a both more compact (fewer LUTs) and faster state machine.
