// Core Debug Adapter
module core_debug_adapter (
    input  wire        clk,
    input  wire        reset,

    input  wire [31:0] dmcontrol,

    output reg         halt_req,
    output reg         resume_req,
    output reg         reset_req,

    // halt-on-reset request, level not pulse
    output wire        reset_halt_req
);

reg resume_level_d;

assign reset_halt_req = dmcontrol[3];

always @(posedge clk or posedge reset) begin
    if (reset) begin
        halt_req      <= 1'b0;
        resume_req    <= 1'b0;
        reset_req     <= 1'b0;
        resume_level_d <= 1'b0;
    end
    else begin
        // Preserve the existing halt/reset paths for this first test.
        halt_req  <= dmcontrol[0] && dmcontrol[31];
        reset_req <= dmcontrol[0] && dmcontrol[29];

        // One pulse when the resume-request level becomes asserted.
        resume_req <= dmcontrol[0] &&
                      dmcontrol[30] &&
                      !resume_level_d;

        resume_level_d <= dmcontrol[0] && dmcontrol[30];
    end
end
endmodule
