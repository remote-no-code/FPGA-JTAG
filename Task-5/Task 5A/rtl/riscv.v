`timescale 1ns/1ps
`default_nettype none

`include "clockworks.v"
`include "emitter_uart.v"

module Memory (
    input             clk,
    input      [31:0] mem_addr,
    output reg [31:0] mem_rdata,
    input             mem_rstrb,
    input      [31:0] mem_wdata,
    input      [3:0]  mem_wmask
);

reg [31:0] MEM [0:1535];

initial begin
    $readmemh("firmware.hex", MEM);
end

wire [29:0] word_addr = mem_addr[31:2];

always @(posedge clk) begin
    if (mem_rstrb)
        mem_rdata <= MEM[word_addr];

    if (mem_wmask[0]) MEM[word_addr][7:0]   <= mem_wdata[7:0];
    if (mem_wmask[1]) MEM[word_addr][15:8]  <= mem_wdata[15:8];
    if (mem_wmask[2]) MEM[word_addr][23:16] <= mem_wdata[23:16];
    if (mem_wmask[3]) MEM[word_addr][31:24] <= mem_wdata[31:24];
end

endmodule


module Processor (
    input         clk,
    input         resetn,

    output [31:0] mem_addr,
    input  [31:0] mem_rdata,
    output        mem_rstrb,
    output [31:0] mem_wdata,
    output [3:0]  mem_wmask,

    input         debug_halt_req,
    input         debug_resume_req,
    input         debug_reset_req,

    output reg    debug_halted,
    output [31:0] debug_pc,

    input  [4:0]  debug_reg_addr,
    output [31:0] debug_reg_data,

    input         debug_reg_we,
    input  [31:0] debug_reg_wdata,

    input         debug_dcsr_we,
    input         debug_dpc_we,
    input  [31:0] debug_dcsr_wdata,
    input  [31:0] debug_dpc_wdata,

    output [31:0] debug_dcsr,
    output [31:0] debug_dpc,

    // General CSR access (trigger registers, misa, ...)
    input  [11:0] debug_csr_addr,
    output [31:0] debug_csr_rdata,
    input         debug_csr_we,
    input  [31:0] debug_csr_wdata,

    input         reset_halt_req
);

reg [31:0] PC = 32'd0;
reg [31:0] instr;
reg [31:0] dpc;

// B2: dcsr as spec fields rather than an opaque word.
//     [31:28] xdebugver=4  [15] ebreakm  [8:6] cause  [2] step  [1:0] prv=3
reg [2:0] dcsr_cause;
reg       dcsr_step;
reg       dcsr_ebreakm;
reg       step_pending;

assign debug_pc   = PC;
assign debug_dpc  = dpc;
assign debug_dcsr = {4'd4, 12'd0, dcsr_ebreakm, 6'd0,
                     dcsr_cause, 3'd0, dcsr_step, 2'b11};

// Instruction decode
wire [6:0] opcode = instr[6:0];
wire opcode_00 = (opcode[1:0] == 2'b11);

wire isALUreg = opcode_00 && (opcode[6:2] == 5'b01100);
wire isALUimm = opcode_00 && (opcode[6:2] == 5'b00100);
wire isLoad   = opcode_00 && (opcode[6:2] == 5'b00000);
wire isStore  = opcode_00 && (opcode[6:2] == 5'b01000);
wire isBranch = opcode_00 && (opcode[6:2] == 5'b11000);
wire isJALR   = opcode_00 && (opcode[6:2] == 5'b11001);
wire isJAL    = opcode_00 && (opcode[6:2] == 5'b11011);
wire isAUIPC  = opcode_00 && (opcode[6:2] == 5'b00101);
wire isLUI    = opcode_00 && (opcode[6:2] == 5'b01101);
wire isSYSTEM = opcode_00 && (opcode[6:2] == 5'b11100);

// B4: ebreak is SYSTEM with funct3=0 and imm=1
wire isEBREAK = isSYSTEM && (funct3 == 3'd0) && (instr[31:20] == 12'h001);

// ---------------------------------------------------------------------
// Trigger module: 2 triggers, mcontrol type 2, match=equal, action=debug
// ---------------------------------------------------------------------
reg        tsel;
reg [31:0] tdata2_0, tdata2_1;
reg        trig_exec_0, trig_store_0, trig_load_0, trig_m_0, trig_dmode_0;
reg        trig_exec_1, trig_store_1, trig_load_1, trig_m_1, trig_dmode_1;
reg        trig_suppress;

wire [31:0] tdata1_rd = {
    4'd2,                                   // [31:28] type = mcontrol
    tsel ? trig_dmode_1 : trig_dmode_0,     // [27]    dmode
    6'd0,                                   // [26:21] maskmax
    1'b0,                                   // [20]    hit
    1'b0,                                   // [19]    select
    1'b0,                                   // [18]    timing
    2'd0,                                   // [17:16] sizelo
    4'd1,                                   // [15:12] action = enter debug
    1'b0,                                   // [11]    chain
    4'd0,                                   // [10:7]  match = equal
    tsel ? trig_m_1     : trig_m_0,         // [6]     m
    1'b0,                                   // [5]
    1'b0,                                   // [4]     s
    1'b0,                                   // [3]     u
    tsel ? trig_exec_1  : trig_exec_0,      // [2]     execute
    tsel ? trig_store_1 : trig_store_0,     // [1]     store
    tsel ? trig_load_1  : trig_load_0       // [0]     load
};

assign debug_csr_rdata =
    (debug_csr_addr == 12'h301) ? 32'h40000100 :               // misa: RV32I
    (debug_csr_addr == 12'h7A0) ? {31'd0, tsel} :              // tselect
    (debug_csr_addr == 12'h7A1) ? tdata1_rd :                  // tdata1
    (debug_csr_addr == 12'h7A2) ? (tsel ? tdata2_1 : tdata2_0) : // tdata2
    (debug_csr_addr == 12'h7A4) ? 32'd4 :                      // tinfo: type 2
                                  32'd0;

// Execute triggers compare the address being fetched, before it runs.
wire trig_exec_hit =
    (trig_exec_0 && trig_m_0 && (PC == tdata2_0)) ||
    (trig_exec_1 && trig_m_1 && (PC == tdata2_1));

// Instruction fields and immediates
wire [31:0] Uimm = {instr[31], instr[30:12], 12'b0};
wire [31:0] Iimm = {{21{instr[31]}}, instr[30:20]};
wire [31:0] Simm = {{21{instr[31]}}, instr[30:25], instr[11:7]};
wire [31:0] Bimm = {{20{instr[31]}}, instr[7], instr[30:25],
                    instr[11:8], 1'b0};
wire [31:0] Jimm = {{12{instr[31]}}, instr[19:12], instr[20],
                    instr[30:21], 1'b0};

wire [4:0] rs1Id  = instr[19:15];
wire [4:0] rs2Id  = instr[24:20];
wire [4:0] rdId   = instr[11:7];
wire [2:0] funct3 = instr[14:12];
wire [6:0] funct7 = instr[31:25];

// Register file
reg [31:0] RegisterBank [1:31];
reg [31:0] rs1;
reg [31:0] rs2;

wire [31:0] rs1_read =
    (rs1Id == 5'd0) ? 32'd0 : RegisterBank[rs1Id];

wire [31:0] rs2_read =
    (rs2Id == 5'd0) ? 32'd0 : RegisterBank[rs2Id];

wire [31:0] debug_reg_read =
    (debug_reg_addr == 5'd0) ? 32'd0 : RegisterBank[debug_reg_addr];

reg [31:0] debug_reg_data_r;
assign debug_reg_data = debug_reg_data_r;

always @(posedge clk) begin
    debug_reg_data_r <= debug_reg_read;
end

integer i;

initial begin
    for (i = 1; i < 32; i = i + 1)
        RegisterBank[i] = 32'd0;
end

// ALU
reg [31:0] aluOut;

wire [31:0] aluIn1 = rs1;
wire [31:0] aluIn2 = (isALUreg || isBranch) ? rs2 : Iimm;
wire [31:0] aluPlus = aluIn1 + aluIn2;

wire [32:0] aluMinus =
    {1'b1, ~aluIn2} + {1'b0, aluIn1} + 33'b1;

wire LT  = (aluIn1[31] ^ aluIn2[31]) ? aluIn1[31] : aluMinus[32];
wire LTU = aluMinus[32];
wire EQ  = (aluMinus[31:0] == 32'd0);

function [31:0] flip32;
    input [31:0] x;
    begin
        flip32 = {
            x[0],  x[1],  x[2],  x[3],  x[4],  x[5],  x[6],  x[7],
            x[8],  x[9],  x[10], x[11], x[12], x[13], x[14], x[15],
            x[16], x[17], x[18], x[19], x[20], x[21], x[22], x[23],
            x[24], x[25], x[26], x[27], x[28], x[29], x[30], x[31]
        };
    end
endfunction

wire [31:0] shifter_in =
    (funct3 == 3'b001) ? flip32(aluIn1) : aluIn1;

wire [31:0] shifter =
    $signed({instr[30] & aluIn1[31], shifter_in}) >>> aluIn2[4:0];

wire [31:0] leftshift = flip32(shifter);

always @(*) begin
    case (funct3)
        3'b000:  aluOut = (funct7[5] & instr[5]) ?
                          aluMinus[31:0] : aluPlus;
        3'b001:  aluOut = leftshift;
        3'b010:  aluOut = {31'd0, LT};
        3'b011:  aluOut = {31'd0, LTU};
        3'b100:  aluOut = aluIn1 ^ aluIn2;
        3'b101:  aluOut = shifter;
        3'b110:  aluOut = aluIn1 | aluIn2;
        3'b111:  aluOut = aluIn1 & aluIn2;
        default: aluOut = 32'd0;
    endcase
end

// Branch condition
reg takeBranch;

always @(*) begin
    case (funct3)
        3'b000:  takeBranch = EQ;
        3'b001:  takeBranch = !EQ;
        3'b100:  takeBranch = LT;
        3'b101:  takeBranch = !LT;
        3'b110:  takeBranch = LTU;
        3'b111:  takeBranch = !LTU;
        default: takeBranch = 1'b0;
    endcase
end

// PC, memory, and writeback
wire [31:0] PCplusImm =
    PC + (instr[3] ? Jimm :
          instr[4] ? Uimm :
                     Bimm);

wire [31:0] PCplus4 = PC + 32'd4;

wire [31:0] loadstore_addr =
    rs1 + (isStore ? Simm : Iimm);

wire mem_byteAccess     = (funct3[1:0] == 2'b00);
wire mem_halfwordAccess = (funct3[1:0] == 2'b01);

wire [15:0] LOAD_halfword =
    loadstore_addr[1] ? mem_rdata[31:16] : mem_rdata[15:0];

wire [7:0] LOAD_byte =
    loadstore_addr[0] ? LOAD_halfword[15:8] : LOAD_halfword[7:0];

wire LOAD_sign =
    !funct3[2] &
    (mem_byteAccess ? LOAD_byte[7] : LOAD_halfword[15]);

wire [31:0] LOAD_data =
    mem_byteAccess     ? {{24{LOAD_sign}}, LOAD_byte} :
    mem_halfwordAccess ? {{16{LOAD_sign}}, LOAD_halfword} :
                         mem_rdata;

wire [31:0] writeBackData =
    (isJAL || isJALR) ? PCplus4 :
    isLUI             ? Uimm :
    isAUIPC           ? PCplusImm :
    isLoad            ? LOAD_data :
                        aluOut;

wire [31:0] nextPC =
    ((isBranch && takeBranch) || isJAL) ? PCplusImm :
    isJALR ? {aluPlus[31:1], 1'b0} :
             PCplus4;

assign mem_wdata[7:0] = rs2[7:0];

assign mem_wdata[15:8] =
    loadstore_addr[0] ? rs2[7:0] : rs2[15:8];

assign mem_wdata[23:16] =
    loadstore_addr[1] ? rs2[7:0] : rs2[23:16];

assign mem_wdata[31:24] =
    loadstore_addr[0] ? rs2[7:0] :
    loadstore_addr[1] ? rs2[15:8] :
                        rs2[31:24];

wire [3:0] STORE_wmask =
    mem_byteAccess ?
        (loadstore_addr[1] ?
            (loadstore_addr[0] ? 4'b1000 : 4'b0100) :
            (loadstore_addr[0] ? 4'b0010 : 4'b0001)
        ) :
    mem_halfwordAccess ?
        (loadstore_addr[1] ? 4'b1100 : 4'b0011) :
        4'b1111;

// Processor state machine
localparam FETCH_INSTR = 3'd0;
localparam WAIT_INSTR  = 3'd1;
localparam FETCH_REGS  = 3'd2;
localparam EXECUTE     = 3'd3;
localparam LOAD        = 3'd4;
localparam WAIT_DATA   = 3'd5;
localparam STORE       = 3'd6;

reg [2:0] state = FETCH_INSTR;

reg halt_pending;

wire writeBackEn =
    (state == EXECUTE && !isBranch && !isStore && !isLoad) ||
    (state == WAIT_DATA);

assign mem_addr =
    (state == WAIT_INSTR || state == FETCH_INSTR) ?
    PC : loadstore_addr;

wire cpu_bus_active =
    resetn && !debug_reset_req && !debug_halted;

assign mem_rstrb =
    cpu_bus_active &&
    ((state == FETCH_INSTR) || (state == LOAD));

assign mem_wmask =
    {4{cpu_bus_active && (state == STORE)}} & STORE_wmask;
    
// Data watchpoints compare the load/store address.
wire trig_ls_hit =
    (((trig_store_0 && isStore) || (trig_load_0 && isLoad)) &&
      trig_m_0 && (loadstore_addr == tdata2_0)) ||
    (((trig_store_1 && isStore) || (trig_load_1 && isLoad)) &&
      trig_m_1 && (loadstore_addr == tdata2_1));

// Sequential control
always @(posedge clk) begin
    if (debug_reset_req || !resetn) begin
        PC           <= 32'd0;
        dpc          <= 32'd0;
        dcsr_cause   <= reset_halt_req ? 3'd3 : 3'd0;
        dcsr_step    <= 1'b0;
        dcsr_ebreakm <= 1'b0;
        step_pending <= 1'b0;
        state        <= FETCH_INSTR;
        // halt-on-reset: come out of reset already halted
        debug_halted <= reset_halt_req;
        tsel          <= 1'b0;
        tdata2_0      <= 32'd0;
        tdata2_1      <= 32'd0;
        trig_exec_0   <= 1'b0;
        trig_store_0  <= 1'b0;
        trig_load_0   <= 1'b0;
        trig_m_0      <= 1'b0;
        trig_dmode_0  <= 1'b0;
        trig_exec_1   <= 1'b0;
        trig_store_1  <= 1'b0;
        trig_load_1   <= 1'b0;
        trig_m_1      <= 1'b0;
        trig_dmode_1  <= 1'b0;
        trig_suppress <= 1'b0;
        
        halt_pending <= 1'b0;
    end
    else begin

        // Finish an in-flight instruction before accepting a normal halt.
        if (debug_halt_req && !debug_halted)
            halt_pending <= 1'b1;
        // Debug write has priority over normal CPU writeback
        if (debug_reg_we && debug_halted) begin
            if (debug_reg_addr != 5'd0)
                RegisterBank[debug_reg_addr] <= debug_reg_wdata;
        end
        else if (writeBackEn && !debug_halted && (rdId != 5'd0)) begin
            RegisterBank[rdId] <= writeBackData;
        end

        if (debug_dcsr_we && debug_halted) begin
            dcsr_ebreakm <= debug_dcsr_wdata[15];
            dcsr_step    <= debug_dcsr_wdata[2];
        end

        if (debug_csr_we) begin
            case (debug_csr_addr)
                12'h7A0: tsel <= debug_csr_wdata[0];

                12'h7A1: begin
                    if (tsel) begin
                        trig_dmode_1 <= debug_csr_wdata[27];
                        trig_m_1     <= debug_csr_wdata[6];
                        trig_exec_1  <= debug_csr_wdata[2];
                        trig_store_1 <= debug_csr_wdata[1];
                        trig_load_1  <= debug_csr_wdata[0];
                    end
                    else begin
                        trig_dmode_0 <= debug_csr_wdata[27];
                        trig_m_0     <= debug_csr_wdata[6];
                        trig_exec_0  <= debug_csr_wdata[2];
                        trig_store_0 <= debug_csr_wdata[1];
                        trig_load_0  <= debug_csr_wdata[0];
                    end
                end

                12'h7A2: begin
                    if (tsel) tdata2_1 <= debug_csr_wdata;
                    else      tdata2_0 <= debug_csr_wdata;
                end

                default: ;
            endcase
        end

        if (debug_halted) begin
            // Debug PC writes take priority over resume.
            if (debug_dpc_we) begin
                dpc   <= debug_dpc_wdata;
                PC    <= debug_dpc_wdata;
                state <= FETCH_INSTR;
            end
            else if (debug_resume_req && !debug_halt_req) begin
                PC             <= dpc;
                state          <= FETCH_INSTR;
                debug_halted   <= 1'b0;
                step_pending   <= dcsr_step;
                trig_suppress  <= 1'b1;
                halt_pending   <= 1'b0;
            end
        end
        else begin
            case (state)
                FETCH_INSTR: begin
                    if (halt_pending || debug_halt_req) begin
                        debug_halted <= 1'b1;
                        dpc          <= PC;
                        dcsr_cause   <= 3'd3;
                        halt_pending <= 1'b0;
                        state        <= FETCH_INSTR;
                    end
                    else if (trig_exec_hit && !trig_suppress) begin
                        debug_halted <= 1'b1;
                        dpc          <= PC;
                        dcsr_cause   <= 3'd2;
                        state        <= FETCH_INSTR;
                    end
                    else begin
                        state <= WAIT_INSTR;
                    end
                end

                WAIT_INSTR: begin
                    instr <= mem_rdata;
                    state <= FETCH_REGS;
                end

                FETCH_REGS: begin
                    rs1   <= rs1_read;
                    rs2   <= rs2_read;
                    state <= EXECUTE;
                end

                EXECUTE: begin
                    PC    <= nextPC;

                    // E2: loads and stores need their memory states. Without
                    // this, LOAD/WAIT_DATA/STORE are unreachable and no store
                    // ever asserts a write mask.
                    state <= isLoad  ? LOAD  :
                             isStore ? STORE :
                                       FETCH_INSTR;

                    trig_suppress <= 1'b0;

                    // ebreak is a SYSTEM instruction, so it always retires here
                    if (isEBREAK && dcsr_ebreakm) begin
                        debug_halted <= 1'b1;
                        dpc          <= PC;
                        dcsr_cause   <= 3'd1;
                        PC           <= PC;
                        state        <= FETCH_INSTR;
                    end
                    // Non-memory instructions retire here; loads and stores
                    // retire in WAIT_DATA / STORE instead.
                    else if (step_pending && !isLoad && !isStore) begin
                        debug_halted <= 1'b1;
                        dpc          <= nextPC;
                        dcsr_cause   <= 3'd4;
                        step_pending <= 1'b0;
                    end

`ifdef BENCH
                    if (isSYSTEM)
                        $finish;
`endif
                end

                LOAD: begin
                    state <= WAIT_DATA;
                end

                WAIT_DATA: begin
                    state <= FETCH_INSTR;

                    // The load has landed; this is where it retires.
                    if (trig_ls_hit) begin
                        debug_halted <= 1'b1;
                        dpc          <= PC;
                        dcsr_cause   <= 3'd2;
                    end
                    else if (step_pending) begin
                        debug_halted <= 1'b1;
                        dpc          <= PC;
                        dcsr_cause   <= 3'd4;
                        step_pending <= 1'b0;
                    end
                end

                STORE: begin
                    state <= FETCH_INSTR;

                    // The write mask asserted this cycle; the store retires here.
                    if (trig_ls_hit) begin
                        debug_halted <= 1'b1;
                        dpc          <= PC;
                        dcsr_cause   <= 3'd2;
                    end
                    else if (step_pending) begin
                        debug_halted <= 1'b1;
                        dpc          <= PC;
                        dcsr_cause   <= 3'd4;
                        step_pending <= 1'b0;
                    end
                end

                default: begin
                    state <= FETCH_INSTR;
                end
            endcase
        end
    end
end

endmodule


module SOC (
    input  wire CLK,
    input  wire RESET,

    input  wire tck,
    input  wire tms,
    input  wire tdi,
    input  wire trst,

    output wire tdo,

    output wire LED_OB,
    output wire LED_OB2,
    output wire LED_OB3,

    input  wire RXD,
    output wire TXD
);

// RISC-V Debug Specification
wire        dmi_valid;
wire [6:0]  dmi_addr;
wire [31:0] dmi_wdata;
wire [1:0]  dmi_op;

wire        dm_valid;
wire [6:0]  dm_addr;
wire [31:0] dm_wdata;
wire [1:0]  dm_op;

wire        cdc_dmi_valid;
wire [6:0]  cdc_dmi_addr;
wire [31:0] cdc_dmi_wdata;
wire [1:0]  cdc_dmi_op;

wire        req_ready;

wire        dm_ready;
wire [31:0] dm_rdata;
wire [1:0]  dm_resp;

wire        dmi_ready;
wire [31:0] dmi_rdata;
wire [1:0]  dmi_resp;

// CDC -> DTM response
wire        resp_valid;
wire [31:0] resp_data;
wire [1:0]  resp_resp;

wire [31:0] dmcontrol;

// Debug Adapter -> CPU
wire debug_halt_req;
wire debug_resume_req;
wire debug_reset_req;

// CPU Debug Status
wire        debug_halted;
wire [31:0] debug_pc;
wire [4:0]  debug_reg_addr;
wire [31:0] debug_reg_data;

// Debug Memory Interface
wire [11:0] debug_csr_addr;
wire [31:0] debug_csr_rdata;
wire        debug_csr_we;
wire [31:0] debug_csr_wdata;
wire        reset_halt_req;
wire [1:0]  dbg_mem_size;

wire        dbg_mem_valid;
wire        dbg_mem_write;
wire [31:0] dbg_mem_addr;
wire [31:0] dbg_mem_wdata;
wire [31:0] dbg_mem_rdata;
wire        dbg_mem_ready;

wire        debug_reg_we;
wire [31:0] debug_reg_wdata;
wire        debug_running;

wire [31:0] debug_dcsr;
wire [31:0] debug_dpc;
wire        debug_dcsr_we;
wire        debug_dpc_we;
wire [31:0] debug_dcsr_wdata;
wire [31:0] debug_dpc_wdata;

assign debug_running = ~debug_halted;

// Clock and reset
wire clk;
wire resetn;


`ifndef SYNTHESIS
assign clk    = CLK;
assign resetn = ~RESET;


`else

Clockworks #(.SLOW(0)) CW (
    .CLK    (CLK),
    .RESET  (RESET),
    .clk    (clk),
    .resetn (resetn)
);

`endif

`ifdef SYNTHESIS

SB_RGBA_DRV #(
    .CURRENT_MODE ("0b1"),
    .RGB0_CURRENT ("0b000001"),
    .RGB1_CURRENT ("0b000001"),
    .RGB2_CURRENT ("0b000001")
) RGB_DRIVER (
    .CURREN   (1'b1),
    .RGBLEDEN (1'b1),

    // RGB0: pin 41, green
    .RGB0PWM  (led_state[1]),

    // RGB1: pin 40, blue
    .RGB1PWM  (led_state[2]),

    // RGB2: pin 39, red
    .RGB2PWM  (led_state[0]),

    .RGB0     (LED_OB3),
    .RGB1     (LED_OB2),
    .RGB2     (LED_OB)
);

`else

// Simple active-low output model for digital simulation.
// This does not model the physical current-source circuitry.
assign LED_OB  = ~led_state[0];
assign LED_OB2 = ~led_state[2];
assign LED_OB3 = ~led_state[1];

`endif

// CPU bus
wire [31:0] mem_addr;
wire [31:0] mem_rdata;
wire        mem_rstrb;
wire [31:0] mem_wdata;
wire [3:0]  mem_wmask;

Processor CPU (
    .clk              (clk),
    .resetn           (resetn),
    .mem_addr         (mem_addr),
    .mem_rdata        (mem_rdata),
    .mem_rstrb        (mem_rstrb),
    .mem_wdata        (mem_wdata),
    .mem_wmask        (mem_wmask),

    .debug_halt_req   (debug_halt_req),
    .debug_resume_req (debug_resume_req),
    .debug_reset_req  (debug_reset_req),

    .debug_halted     (debug_halted),
    .debug_pc         (debug_pc),

    .debug_reg_addr   (debug_reg_addr),
    .debug_reg_data   (debug_reg_data),

    .debug_reg_we     (debug_reg_we),
    .debug_reg_wdata  (debug_reg_wdata),

    .debug_dcsr       (debug_dcsr),
    .debug_dpc        (debug_dpc),

    .debug_dcsr_we    (debug_dcsr_we),
    .debug_dpc_we     (debug_dpc_we),

    .debug_dcsr_wdata (debug_dcsr_wdata),
    .debug_dpc_wdata  (debug_dpc_wdata),

    .debug_csr_addr   (debug_csr_addr),
    .debug_csr_rdata  (debug_csr_rdata),
    .debug_csr_we     (debug_csr_we),
    .debug_csr_wdata  (debug_csr_wdata),

    .reset_halt_req   (reset_halt_req)
);


// Address decode
localparam [31:0] RAM_END_EXCLUSIVE = 32'h0000_1800;
localparam [31:0] UART_BASE         = 32'h4000_0000;
localparam [31:0] LED_OUT_ADDR      = 32'h4000_1000;

// CPU address selection
wire is_ram =
    (mem_addr < RAM_END_EXCLUSIVE);

wire is_uart =
    (mem_addr[31:12] == UART_BASE[31:12]);

// Select the four-byte LED register.
wire is_led =
    (mem_addr[31:2] == LED_OUT_ADDR[31:2]);

// Debug address selection
wire dbg_is_ram =
    (dbg_mem_addr < RAM_END_EXCLUSIVE);

wire dbg_is_led =
    (dbg_mem_addr[31:2] == LED_OUT_ADDR[31:2]);

// A halted-hart debug request owns the selected memory/peripheral path.
wire dbg_selected =
    debug_halted && dbg_mem_valid;

// Preserve the working CPU instruction-fetch timing.
wire cpu_ram_selected = is_ram;

// Debug byte-lane selection
wire [3:0] dbg_wmask =
    (dbg_mem_size == 2'd0) ?
        (4'b0001 << dbg_mem_addr[1:0]) :
    (dbg_mem_size == 2'd1) ?
        (dbg_mem_addr[1] ? 4'b1100 : 4'b0011) :
        4'b1111;


// --------------------------------------------------
// RAM routing
// --------------------------------------------------

wire [31:0] ram_rdata;
wire [31:0] ram_addr;
wire        ram_rstrb;
wire [31:0] ram_wdata;
wire [3:0]  ram_wmask;

assign ram_addr =
    dbg_selected ?
        (dbg_is_ram ? dbg_mem_addr : 32'd0) :
        (cpu_ram_selected ? mem_addr : 32'd0);

assign ram_rstrb =
    dbg_selected ?
        (dbg_is_ram && !dbg_mem_write) :
        (cpu_ram_selected && mem_rstrb);

assign ram_wdata =
    dbg_selected ? dbg_mem_wdata : mem_wdata;

assign ram_wmask =
    dbg_selected ?
        ((dbg_is_ram && dbg_mem_write) ?
            dbg_wmask : 4'b0000) :
        ((!debug_halted && cpu_ram_selected) ?
            mem_wmask : 4'b0000);

Memory RAM (
    .clk       (clk),
    .mem_addr  (ram_addr),
    .mem_rdata (ram_rdata),
    .mem_rstrb (ram_rstrb),
    .mem_wdata (ram_wdata),
    .mem_wmask (ram_wmask)
);


// --------------------------------------------------
// LED register routing: CPU or halted-hart debugger
// --------------------------------------------------

wire        led_selected;
wire [31:0] led_wdata;
wire [3:0]  led_wmask;
wire [31:0] led_rdata;
wire [2:0]  led_state;

assign led_selected =
    dbg_selected ?
        dbg_is_led :
        (!debug_halted && is_led);

assign led_wdata =
    dbg_selected ? dbg_mem_wdata : mem_wdata;

assign led_wmask =
    dbg_selected ?
        ((dbg_is_led && dbg_mem_write) ?
            dbg_wmask : 4'b0000) :
        ((!debug_halted && is_led) ?
            mem_wmask : 4'b0000);

led_gpio LED_GPIO (
    .clk       (clk),
    .resetn    (resetn),

    .select    (led_selected),
    .wdata     (led_wdata),
    .wmask     (led_wmask),

    .rdata     (led_rdata),
    .led_state (led_state)
);


// --------------------------------------------------
// Debug response
// --------------------------------------------------

reg        dbg_mem_ready_r;
reg        dbg_ram_response_r;
reg        dbg_led_response_r;
reg [31:0] dbg_led_rdata_r;

always @(posedge clk or negedge resetn) begin
    if (!resetn) begin
        dbg_mem_ready_r    <= 1'b0;
        dbg_ram_response_r <= 1'b0;
        dbg_led_response_r <= 1'b0;
        dbg_led_rdata_r    <= 32'd0;
    end
    else begin
        // Retain completion for unmapped requests.
        dbg_mem_ready_r <= dbg_selected;

        // Record the target associated with this response.
        dbg_ram_response_r <= dbg_selected && dbg_is_ram;
        dbg_led_response_r <= dbg_selected && dbg_is_led;

        if (dbg_selected && dbg_is_led)
            dbg_led_rdata_r <= led_rdata;
        else
            dbg_led_rdata_r <= 32'd0;
    end
end

assign dbg_mem_ready = dbg_mem_ready_r;

assign dbg_mem_rdata =
    dbg_ram_response_r ? ram_rdata :
    dbg_led_response_r ? dbg_led_rdata_r :
                         32'h0000_0000;


// --------------------------------------------------
// CPU read-data selection
// --------------------------------------------------

wire [31:0] uart_rdata;

assign mem_rdata =
    is_ram  ? ram_rdata :
    is_uart ? uart_rdata :
    is_led  ? led_rdata :
              32'h0000_0000;
              
              
riscv_jtag_dtm dtm (
    .tck        (tck),
    .tms        (tms),
    .tdi        (tdi),
    .n_trst     (trst),  // C3: TAP held permanently out of reset
    .tdo        (tdo),

    .dmi_valid  (dmi_valid),
    .dmi_addr   (dmi_addr),
    .dmi_wdata  (dmi_wdata),
    .dmi_op     (dmi_op),

    .resp_valid (resp_valid),
    .resp_data  (resp_data),
    .resp_resp  (resp_resp),

    .req_ready  (req_ready)
);

dmi_cdc dmi_cdc_inst (
    .tck        (tck),
    .trst_n     (trst),

    .req_valid  (dmi_valid),
    .req_addr   (dmi_addr),
    .req_data   (dmi_wdata),
    .req_op     (dmi_op),

    .req_ready  (req_ready),

    .clk        (clk),
    .resetn     (resetn),

    .dmi_valid  (cdc_dmi_valid),
    .dmi_addr   (cdc_dmi_addr),
    .dmi_data   (cdc_dmi_wdata),
    .dmi_op     (cdc_dmi_op),

    // Response from DMI Interface
    .dmi_ready  (dmi_ready),
    .dmi_rdata  (dmi_rdata),
    .dmi_resp   (dmi_resp),

    // Response back to DTM
    .resp_valid (resp_valid),
    .resp_data  (resp_data),
    .resp_resp  (resp_resp)
);

dmi_interface dmi_if (
    .clk       (clk),
    .reset     (!resetn),

    .dmi_valid (cdc_dmi_valid),
    .dmi_addr  (cdc_dmi_addr),
    .dmi_wdata (cdc_dmi_wdata),
    .dmi_op    (cdc_dmi_op),

    .dm_valid  (dm_valid),
    .dm_addr   (dm_addr),
    .dm_wdata  (dm_wdata),
    .dm_op     (dm_op),

    .dm_ready  (dm_ready),
    .dm_rdata  (dm_rdata),
    .dm_resp   (dm_resp),

    .dmi_ready (dmi_ready),
    .dmi_rdata (dmi_rdata),
    .dmi_resp  (dmi_resp)
);

riscv_debug_module_minimal debug_module (
    .clk            (clk),
    .reset          (!resetn),

    .dm_valid       (dm_valid),
    .dm_addr        (dm_addr),
    .dm_wdata       (dm_wdata),
    .dm_op          (dm_op),

    .dm_ready       (dm_ready),
    .dm_rdata       (dm_rdata),
    .dm_resp        (dm_resp),

    .debug_halted   (debug_halted),
    .debug_pc       (debug_pc),
    .debug_reg_data (debug_reg_data),
    .debug_reg_addr (debug_reg_addr),

    .dmcontrol      (dmcontrol),

    .mem_valid      (dbg_mem_valid),
    .mem_write      (dbg_mem_write),
    .mem_addr       (dbg_mem_addr),
    .mem_wdata      (dbg_mem_wdata),
    .mem_size       (dbg_mem_size),

    .debug_csr_addr (debug_csr_addr),
    .debug_csr_rdata(debug_csr_rdata),
    .debug_csr_we   (debug_csr_we),
    .debug_csr_wdata(debug_csr_wdata),

    .debug_reg_we   (debug_reg_we),
    .debug_reg_wdata(debug_reg_wdata),

    .mem_rdata      (dbg_mem_rdata),
    .mem_ready      (dbg_mem_ready),

    .debug_dcsr     (debug_dcsr),
    .debug_dpc      (debug_dpc),

    .debug_dcsr_we  (debug_dcsr_we),
    .debug_dpc_we   (debug_dpc_we),

    .debug_dcsr_wdata(debug_dcsr_wdata),
    .debug_dpc_wdata (debug_dpc_wdata)
);

core_debug_adapter adapter (
    .clk            (clk),
    .reset          (!resetn),

    .dmcontrol      (dmcontrol),

    .reset_halt_req (reset_halt_req),

    .halt_req       (debug_halt_req),
    .resume_req     (debug_resume_req),
    .reset_req      (debug_reset_req)
);

endmodule
