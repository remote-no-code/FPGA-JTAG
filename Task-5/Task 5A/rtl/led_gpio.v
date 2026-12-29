module led_gpio (
    input  wire        clk,
    input  wire        resetn,

    input  wire        select,
    input  wire [31:0] wdata,
    input  wire [3:0]  wmask,

    output wire [31:0] rdata,
    output wire [2:0]  led_state
);

    reg [2:0] led_out;

    always @(posedge clk or negedge resetn) begin
        if (!resetn)
            led_out <= 3'b000;
        else if (select && wmask[0])
            led_out <= wdata[2:0];
    end

    assign rdata     = {29'd0, led_out};
    assign led_state = led_out;

endmodule
