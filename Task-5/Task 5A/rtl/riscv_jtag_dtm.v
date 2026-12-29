
module riscv_jtag_dtm(
    input  wire        tck,
    input  wire        tms,
    input  wire        tdi,
    input  wire        n_trst,
    output wire        tdo,

    // DMI Request
    output reg        dmi_valid,
    output reg [6:0]  dmi_addr,
    output reg [31:0] dmi_wdata,
    output reg [1:0]  dmi_op,

    // DMI Response
    input  wire        resp_valid,
    input  wire [31:0] resp_data,
    input  wire [1:0]  resp_resp,
    input  wire        req_ready
);

wire [40:0] final_shift;
assign final_shift = {tdi, dr_shift[40:1]};

// C1: IDCODE and DTMCS are 32-bit DRs. Shifting them through all 41 bits
// appended 9 phantom bits, which a debugger counts as a second TAP.
wire [40:0] final_shift32;
assign final_shift32 = {9'd0, tdi, dr_shift[31:1]};

// TAP states
parameter TEST_LOGIC_RESET = 4'h0;
parameter RUN_TEST_IDLE    = 4'h1;
parameter SHIFT_IR        = 4'h2;
parameter UPDATE_IR       = 4'h3;
parameter SELECT_IR_SCAN  = 4'h4;
parameter CAPTURE_IR      = 4'h5;
parameter EXIT1_IR        = 4'h6;
parameter PAUSE_IR        = 4'h7;
parameter EXIT2_IR        = 4'h8;
parameter SHIFT_DR        = 4'h9;
parameter UPDATE_DR       = 4'hA;
parameter SELECT_DR_SCAN  = 4'hB;
parameter CAPTURE_DR      = 4'hC;
parameter EXIT1_DR        = 4'hD;
parameter PAUSE_DR        = 4'hE;
parameter EXIT2_DR        = 4'hF;

reg [3:0] state;
reg [3:0] next_state;

// JTAG instructions
parameter IDCODE = 5'b00001;
parameter DTMCS  = 5'b10000;
parameter DMI    = 5'b10001;
parameter BYPASS = 5'b11111;

localparam [31:0] IDCODE_VALUE = 32'h81262777;

// Registers
reg [4:0]  ir;
reg [4:0]  ir_shift;
reg [31:0] dtmcs_reg;
reg [40:0] dr_shift;
reg        bypass_bit;
reg [31:0] dmi_rdata_reg;
reg [1:0]  dmi_resp_reg;
reg        tdo_reg;
reg dmi_pending;

assign tdo = tdo_reg;

initial begin
    state         = TEST_LOGIC_RESET;
    ir            = IDCODE;
    ir_shift      = IDCODE;
    dtmcs_reg     = 32'h00005071;  // idle=5, abits=7, version=1 (0.13)
    dr_shift      = 41'd0;
    dmi_valid     = 1'b0;
    dmi_addr      = 7'd0;
    dmi_wdata     = 32'd0;
    dmi_op        = 2'b00;
    bypass_bit    = 1'b0;
    dmi_rdata_reg = 32'd0;
    dmi_resp_reg  = 2'b00;
    tdo_reg       = 1'b0;
    dmi_pending = 1'b0;
end

// TAP state register
always @(posedge tck or negedge n_trst) begin
    if (!n_trst)
        state <= TEST_LOGIC_RESET;
    else
        state <= next_state;
end

// TAP next-state logic
always @(*) begin
    case (state)
        TEST_LOGIC_RESET: next_state = tms ? TEST_LOGIC_RESET : RUN_TEST_IDLE;
        RUN_TEST_IDLE:    next_state = tms ? SELECT_DR_SCAN : RUN_TEST_IDLE;
        SELECT_DR_SCAN:   next_state = tms ? SELECT_IR_SCAN : CAPTURE_DR;
        CAPTURE_DR:       next_state = tms ? EXIT1_DR : SHIFT_DR;
        SHIFT_DR:         next_state = tms ? EXIT1_DR : SHIFT_DR;
        EXIT1_DR:         next_state = tms ? UPDATE_DR : PAUSE_DR;
        PAUSE_DR:         next_state = tms ? EXIT2_DR : PAUSE_DR;
        EXIT2_DR:         next_state = tms ? UPDATE_DR : SHIFT_DR;
        UPDATE_DR:        next_state = tms ? SELECT_DR_SCAN : RUN_TEST_IDLE;
        SELECT_IR_SCAN:   next_state = tms ? TEST_LOGIC_RESET : CAPTURE_IR;
        CAPTURE_IR:       next_state = tms ? EXIT1_IR : SHIFT_IR;
        SHIFT_IR:         next_state = tms ? EXIT1_IR : SHIFT_IR;
        EXIT1_IR:         next_state = tms ? UPDATE_IR : PAUSE_IR;
        PAUSE_IR:         next_state = tms ? EXIT2_IR : PAUSE_IR;
        EXIT2_IR:         next_state = tms ? UPDATE_IR : SHIFT_IR;
        UPDATE_IR:        next_state = tms ? SELECT_DR_SCAN : RUN_TEST_IDLE;
        default:          next_state = TEST_LOGIC_RESET;
    endcase
end

// Instruction register
always @(posedge tck or negedge n_trst) begin
    if (!n_trst) begin
        ir       <= IDCODE;
        ir_shift <= IDCODE;
    end
    else begin
        case (state)
            // C3: mandated by IEEE 1149.1, and the only thing that loads a
            // valid IR now that nTRST no longer resets the TAP.
            TEST_LOGIC_RESET: begin
                ir       <= IDCODE;
                ir_shift <= IDCODE;
            end

            CAPTURE_IR: ir_shift <= IDCODE;
            SHIFT_IR:   ir_shift <= {tdi, ir_shift[4:1]};
            UPDATE_IR:  ir <= ir_shift;
            default:;
        endcase
    end
end

// Data register and DMI interface
always @(posedge tck or negedge n_trst) begin
    if (!n_trst) begin
        dr_shift   <= 41'd0;
        bypass_bit <= 1'b0;
        dmi_valid  <= 1'b0;
        dmi_addr   <= 7'd0;
        dmi_wdata  <= 32'd0;
        dmi_op     <= 2'b00;
        dmi_pending <= 1'b0;
    end
    else begin
        dmi_valid <= 1'b0;
        
        if (resp_valid) dmi_pending <= 1'b0;

        case (state)
            CAPTURE_DR: begin
                case (ir)
                    IDCODE: dr_shift <= {9'd0, IDCODE_VALUE};
                    DTMCS:  dr_shift <= {9'd0, dtmcs_reg};
                    DMI: begin
                        if (dmi_pending)
                            dr_shift <= {7'd0, 32'd0, 2'b11};
                        else
                            dr_shift <= {7'd0, dmi_rdata_reg, dmi_resp_reg};
                    end
                    BYPASS: bypass_bit <= 1'b0;
                    default: dr_shift <= 41'd0;
                endcase
            end

            SHIFT_DR: begin
                case (ir)
                    IDCODE, DTMCS:
                        dr_shift <= final_shift32;

                    DMI: begin
                        dr_shift <= final_shift;
                    end

                    BYPASS:
                        bypass_bit <= tdi;

                    // unimplemented instructions behave as BYPASS
                    default:
                        bypass_bit <= tdi;
                endcase
            end

            UPDATE_DR: begin
                dmi_valid <= 1'b0;

                case (ir)
                    DTMCS: begin
                        if (dr_shift[16]) begin
                            dmi_valid <= 1'b0;
                            dmi_op    <= 2'b00;
                        end
                    end

                    DMI: begin
                        if (req_ready && !dmi_pending && ((dr_shift[1:0] == 2'b01) || (dr_shift[1:0] == 2'b10))) begin
                            dmi_addr  <= dr_shift[40:34];
                            dmi_wdata <= dr_shift[33:2];
                            dmi_op    <= dr_shift[1:0];
                            dmi_valid <= 1'b1;
                            dmi_pending <= 1'b1;
                        end
                    end

                    default:;
                endcase
            end

            default:;
        endcase
    end
end

// Latch DMI response
always @(posedge tck or negedge n_trst) begin
    if (!n_trst) begin
        dmi_rdata_reg <= 32'd0;
        dmi_resp_reg  <= 2'b00;
    end
    else if (state == UPDATE_DR && ir == DTMCS && dr_shift[16]) begin
        dmi_rdata_reg <= 32'd0;
        dmi_resp_reg  <= 2'b00;
    end
    else if (resp_valid) begin
        dmi_rdata_reg <= resp_data;
        dmi_resp_reg  <= resp_resp;
    end
end

// Generate TDO.
//
// IEEE 1149.1: TDO changes on the falling edge of TCK and is driven straight
// from the selected shift register, so the host samples it on the next rising
// edge. This was previously registered on posedge and then again on negedge,
// which delayed the stream by a whole TCK period - the host's first sample hit
// a spurious 0 rather than IDCODE[0], and a debugger reads a leading zero bit
// as a device sitting in BYPASS, inventing an extra TAP in the chain.
always @(negedge tck or negedge n_trst) begin
    if (!n_trst)
        tdo_reg <= 1'b0;
    else if (state == SHIFT_DR) begin
        case (ir)
            IDCODE, DTMCS, DMI: tdo_reg <= dr_shift[0];
            // An unimplemented instruction must select BYPASS, not drive 0.
            default:            tdo_reg <= bypass_bit;
        endcase
    end
    else if (state == SHIFT_IR)
        tdo_reg <= ir_shift[0];
    else
        tdo_reg <= 1'b0;
end

endmodule
