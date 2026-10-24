`include "me_defs.vh"

module uart_rx (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid,
    output reg        frame_err
);

    localparam BAUD_DIV  = `CLK_FREQ_HZ / `BAUD_RATE;  // 868
    localparam BAUD_HALF = BAUD_DIV / 2;                 // 434

    reg rx_ff1, rx_ff2;
    always @(posedge clk) begin
        if (rst) begin
            rx_ff1 <= 1'b1;
            rx_ff2 <= 1'b1;
        end else begin
            rx_ff1 <= rx;
            rx_ff2 <= rx_ff1;
        end
    end

    localparam S_IDLE  = 2'd0;
    localparam S_START = 2'd1;
    localparam S_DATA  = 2'd2;
    localparam S_STOP  = 2'd3;

    reg [1:0] state;

    reg [19:0] cnt;
    reg  [2:0] bit_idx;
    reg  [7:0] shift_reg;
endmodule