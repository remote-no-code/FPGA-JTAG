// RISC-V Abstract Access Unit
//
// Access Register and Access Memory abstract commands, per RISC-V External
// Debug Support v0.13.2.
//
//   Access Register: aarsize[22:20] postinc[19] postexec[18]
//                    transfer[17] write[16] regno[15:0]
//   Access Memory:   aamsize[22:20] postinc[19] write[16]
//                    arg0 (data0) = data, arg1 (data1) = address
//
module abstract_access_unit(
    input wire        clk,
    input wire        reset,
    input wire        start,
    input wire [31:0] command,
    input wire [31:0] debug_pc,

    output reg [4:0]  debug_reg_addr,
    input wire [31:0] debug_reg_data,

    input wire [31:0] data0_in,
    input wire [31:0] data1_in,
    output reg [31:0] data0_out,
    output reg [31:0] data1_out,

    // Memory interface
    output reg        mem_valid,
    output reg        mem_write,
    output reg [31:0] mem_addr,
    output reg [31:0] mem_wdata,
    output reg [1:0]  mem_size,
    input wire [31:0] mem_rdata,
    input wire        mem_ready,

    output reg        debug_reg_we,
    output reg [31:0] debug_reg_wdata,

    output reg        busy,
    output reg        done,

    input wire [31:0] debug_dcsr,
    input wire [31:0] debug_dpc,
    output reg        debug_dcsr_we,
    output reg        debug_dpc_we,
    output reg [31:0] debug_dcsr_wdata,
    output reg [31:0] debug_dpc_wdata,

    // General CSR access into the core (trigger registers, misa, ...)
    output wire [11:0] debug_csr_addr,
    input  wire [31:0] debug_csr_rdata,
    output reg         debug_csr_we,
    output reg [31:0]  debug_csr_wdata,

    output reg [2:0]   cmd_error
);

localparam CMD_ACCESS_REGISTER = 8'h00;
localparam CMD_ACCESS_MEMORY   = 8'h02;

// Command decode
wire [7:0]  cmdtype           = command[31:24];
wire [2:0]  cmd_size          = command[22:20];
wire        cmd_postincrement = command[19];
wire        cmd_postexec      = command[18];
wire        cmd_transfer      = command[17];
wire        cmd_write         = command[16];
wire [15:0] cmd_regno         = command[15:0];

wire       reg_is_gpr  = (cmd_regno[15:5] == 11'h80);
wire       reg_is_dcsr = (cmd_regno == 16'h7B0);
wire       reg_is_dpc  = (cmd_regno == 16'h7B1);
wire       reg_is_csr  = (cmd_regno[15:12] == 4'h0);
wire [4:0] reg_index   = cmd_regno[4:0];

assign debug_csr_addr = cmd_regno[11:0];

wire access_reg = (cmdtype == CMD_ACCESS_REGISTER);
wire access_mem = (cmdtype == CMD_ACCESS_MEMORY);

// Registers are 32-bit only; memory supports 8, 16 and 32-bit.
wire reg_size_ok = (cmd_size == 3'd2);
wire mem_size_ok = (cmd_size <= 3'd2);

wire mem_aligned =
    (cmd_size == 3'd0) ? 1'b1 :
    (cmd_size == 3'd1) ? (data1_in[0] == 1'b0) :
                         (data1_in[1:0] == 2'b00);

wire [31:0] mem_incr =
    (cmd_size == 3'd0) ? 32'd1 :
    (cmd_size == 3'd1) ? 32'd2 :
                         32'd4;

// Sub-word extraction from the 32-bit RAM word.
wire [4:0]  rd_shift = {mem_addr[1:0], 3'b000};
wire [31:0] rd_moved = mem_rdata >> rd_shift;
wire [31:0] rd_sized =
    (mem_size == 2'd0) ? {24'd0, rd_moved[7:0]}  :
    (mem_size == 2'd1) ? {16'd0, rd_moved[15:0]} :
                         rd_moved;

// Write data placed into the addressed lane.
wire [4:0]  wr_shift = {data1_in[1:0], 3'b000};
wire [31:0] wr_moved = data0_in << wr_shift;

localparam IDLE             = 3'd0;
localparam DO_REG_WRITE     = 3'd1;
localparam WAIT_REG_READ    = 3'd2;
localparam WAIT_MEM_READ    = 3'd3;
localparam WAIT_MEM_WRITE   = 3'd4;
localparam WAIT_REG_CAPTURE = 3'd5;
localparam FINISH           = 3'd6;

reg [2:0] state;

always @(posedge clk or posedge reset) begin
    if (reset) begin
        state            <= IDLE;
        busy             <= 1'b0;
        done             <= 1'b0;
        debug_reg_addr   <= 5'd0;
        data0_out        <= 32'd0;
        data1_out        <= 32'd0;
        mem_valid        <= 1'b0;
        mem_write        <= 1'b0;
        mem_addr         <= 32'd0;
        mem_wdata        <= 32'd0;
        mem_size         <= 2'd2;
        debug_reg_we     <= 1'b0;
        debug_dcsr_we    <= 1'b0;
        debug_dpc_we     <= 1'b0;
        debug_dcsr_wdata <= 32'd0;
        debug_dpc_wdata  <= 32'd0;
        debug_csr_we     <= 1'b0;
        debug_csr_wdata  <= 32'd0;
        cmd_error        <= 3'd0;
    end
    else begin
        done          <= 1'b0;
        mem_valid     <= 1'b0;
        mem_write     <= 1'b0;
        debug_reg_we  <= 1'b0;
        debug_dcsr_we <= 1'b0;
        debug_dpc_we  <= 1'b0;
        debug_csr_we  <= 1'b0;

        case (state)
            IDLE: begin
                busy <= 1'b0;

                if (start) begin
                    busy      <= 1'b1;
                    cmd_error <= 3'd0;

                    // data0/data1 default to passing through unchanged. The
                    // debug module latches both when the command completes, so
                    // without this a write command would clobber them.
                    data0_out <= data0_in;
                    data1_out <= data1_in;

                    // ---------------- Access Register ----------------
                    if (access_reg && cmd_transfer && reg_size_ok) begin
                        if (reg_is_gpr) begin
                            debug_reg_addr <= reg_index;

                            if (cmd_write) begin
                                debug_reg_wdata <= data0_in;
                                state <= DO_REG_WRITE;
                            end
                            else if (reg_index == 5'd0) begin
                                data0_out <= 32'd0;
                                state <= FINISH;
                            end
                            else begin
                                state <= WAIT_REG_CAPTURE;
                            end
                        end
                        else if (reg_is_dcsr || reg_is_dpc) begin
                            if (cmd_write) begin
                                if (reg_is_dcsr) begin
                                    debug_dcsr_wdata <= data0_in;
                                    debug_dcsr_we    <= 1'b1;
                                end
                                else begin
                                    debug_dpc_wdata <= data0_in;
                                    debug_dpc_we    <= 1'b1;
                                end
                            end
                            else begin
                                data0_out <= reg_is_dcsr ? debug_dcsr : debug_dpc;
                            end

                            state <= FINISH;
                        end
                        else if (reg_is_csr) begin
                            // The core answers combinationally, so the read
                            // data is already valid here.
                            if (cmd_write) begin
                                debug_csr_wdata <= data0_in;
                                debug_csr_we    <= 1'b1;
                            end
                            else begin
                                data0_out <= debug_csr_rdata;
                            end

                            state <= FINISH;
                        end
                        else begin
                            cmd_error <= 3'd2;
                            state <= FINISH;
                        end
                    end

                    // Access Register with transfer=0 is a legal no-op.
                    else if (access_reg && !cmd_transfer) begin
                        state <= FINISH;
                    end

                    // ---------------- Access Memory ----------------
                    else if (access_mem) begin
                        if (!mem_size_ok || !mem_aligned) begin
                            busy      <= 1'b0;
                            done      <= 1'b1;
                            cmd_error <= 3'd2;
                        end
                        else begin
                            mem_addr  <= data1_in;
                            mem_size  <= cmd_size[1:0];
                            mem_valid <= 1'b1;
                            mem_write <= cmd_write;

                            if (cmd_write)
                                mem_wdata <= wr_moved;

                            // aampostincrement: advance the address so a block
                            // transfer needs one command per word, not three.
                            if (cmd_postincrement)
                                data1_out <= data1_in + mem_incr;

                            state <= cmd_write ? WAIT_MEM_WRITE : WAIT_MEM_READ;
                        end
                    end

                    else begin
                        busy      <= 1'b0;
                        done      <= 1'b1;
                        cmd_error <= 3'd2;
                    end
                end
            end

            DO_REG_WRITE: begin
                debug_reg_we <= 1'b1;
                state <= FINISH;
            end

            WAIT_REG_CAPTURE: begin
                state <= WAIT_REG_READ;
            end

            WAIT_REG_READ: begin
                data0_out <= debug_reg_data;
                state <= FINISH;
            end

            WAIT_MEM_READ: begin
                mem_valid <= 1'b1;

                if (mem_ready) begin
                    data0_out <= rd_sized;
                    busy      <= 1'b0;
                    done      <= 1'b1;
                    mem_valid <= 1'b0;
                    state     <= IDLE;
                end
            end

            WAIT_MEM_WRITE: begin
                mem_valid <= 1'b1;
                mem_write <= 1'b1;

                if (mem_ready) begin
                    mem_valid <= 1'b0;
                    mem_write <= 1'b0;
                    state     <= FINISH;
                end
            end

            FINISH: begin
                busy          <= 1'b0;
                done          <= 1'b1;
                mem_valid     <= 1'b0;
                mem_write     <= 1'b0;
                debug_reg_we  <= 1'b0;
                debug_dcsr_we <= 1'b0;
                debug_dpc_we  <= 1'b0;
                state         <= IDLE;
            end

            default: begin
                state <= FINISH;
            end
        endcase
    end
end

endmodule
