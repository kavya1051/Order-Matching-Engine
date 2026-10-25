// Latency : 10 bit-times = 10 * BAUD_DIV cycles per byte.
//           tx_ready goes low on the cycle the byte is accepted and returns
//           high after the stop bit completes.

`include "me_defs.vh"

module uart_tx (
    input  wire       clk,
    input  wire       rst,
    input  wire       tx_valid,
    input  wire [7:0] tx_data,
    output reg        tx_ready,
    output reg        tx
);

    // Baud timing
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

    // Main FSM
    always @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            tx_ready <= 1'b1;
            tx       <= 1'b1;
            baud_cnt <= 20'd0;
            bit_cnt  <= 4'd0;
            shift_reg<= 10'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    tx       <= 1'b1;    // line idle high
                    tx_ready <= 1'b1;
                    if (tx_valid) begin
                        // Accept byte: load shift register = {stop, data, start}
                        shift_reg <= {1'b1, tx_data, 1'b0};
                        tx_ready  <= 1'b0;
                        tx        <= 1'b0;  // start bit immediately
                        baud_cnt  <= 20'd0;
                        bit_cnt   <= 4'd0;
                        state     <= S_SEND;
                    end
                end

                S_SEND: begin
                    if (baud_cnt == BAUD_DIV[19:0] - 20'd1) begin
                        baud_cnt  <= 20'd0;
                        shift_reg <= {1'b1, shift_reg[9:1]};   // shift right
                        tx        <= shift_reg[1];              // next bit
                        if (bit_cnt == 4'd9) begin
                            // All 10 bit-times done (start + 8 data + stop)
                            state    <= S_IDLE;
                            tx_ready <= 1'b1;
                        end else begin
                            bit_cnt <= bit_cnt + 4'd1;
                        end
                    end else begin
                        baud_cnt <= baud_cnt + 20'd1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
