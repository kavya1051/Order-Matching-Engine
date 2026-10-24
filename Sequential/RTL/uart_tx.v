`include "me_defs.vh"

module uart_tx (
    input  wire       clk,
    input  wire       rst,
    input  wire       tx_valid,
    input  wire [7:0] tx_data,
    output reg        tx_ready,
    output reg        tx
);

     localparam BAUD_DIV = `CLK_FREQ_HZ / `BAUD_RATE;   // 868

    // FSM
    localparam S_IDLE = 1'b0;
    localparam S_SEND = 1'b1;

    reg state;

    // Datapath registers
    // shift_reg holds: {stop=1, data[7:0], start=0} = 10 bits
    // We shift right each baud period; tx <= shift_reg[0]
    reg [9:0] shift_reg;

    // 20-bit baud counter; 4-bit bit counter (0..9)
    reg [19:0] baud_cnt;
    reg  [3:0] bit_cnt;

endmodule