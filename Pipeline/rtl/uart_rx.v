// =============================================================================
// File        : uart_rx.v
// =============================================================================

`include "me_defs.vh"

module uart_rx (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid,
    output reg        frame_err
);

    // -------------------------------------------------------------------------
    // Baud timing
    // -------------------------------------------------------------------------
    localparam BAUD_DIV  = `CLK_FREQ_HZ / `BAUD_RATE;  // 868
    localparam BAUD_HALF = BAUD_DIV / 2;                 // 434

    // -------------------------------------------------------------------------
    // 2-FF input synchroniser (meta-stability protection)
    // -------------------------------------------------------------------------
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

    // -------------------------------------------------------------------------
    // FSM state encoding
    // -------------------------------------------------------------------------
    localparam S_IDLE  = 2'd0;
    localparam S_START = 2'd1;
    localparam S_DATA  = 2'd2;
    localparam S_STOP  = 2'd3;

    reg [1:0] state;

    // -------------------------------------------------------------------------
    // Counters and shift register
    // -------------------------------------------------------------------------
    // 20-bit counter supports BAUD_DIV up to 2^20 = 1 048 576
    // (allows CLK_FREQ_HZ / BAUD_RATE up to that value)
    reg [19:0] cnt;
    reg  [2:0] bit_idx;
    reg  [7:0] shift_reg;

    // -------------------------------------------------------------------------
    // Main FSM
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            cnt       <= 20'd0;
            bit_idx   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
            frame_err <= 1'b0;
        end else begin
            // Default: pulse outputs are 0
            valid     <= 1'b0;
            frame_err <= 1'b0;

            case (state)
                // Wait for falling edge (start bit)
                S_IDLE: begin
                    if (!rx_ff2) begin
                        state <= S_START;
                        cnt   <= 20'd0;
                    end
                end

                // Count to mid-point of start bit to verify it is still low
                S_START: begin
                    if (cnt == BAUD_HALF[19:0] - 20'd1) begin
                        if (rx_ff2) begin
                            // False start (noise); return to idle
                            state <= S_IDLE;
                        end else begin
                            state   <= S_DATA;
                            bit_idx <= 3'd0;
                            cnt     <= 20'd0;
                        end
                    end else begin
                        cnt <= cnt + 20'd1;
                    end
                end

                // Receive 8 data bits, LSB first, sample at mid-bit
                S_DATA: begin
                    if (cnt == BAUD_HALF[19:0]) begin
                        // Sample at mid-bit
                        shift_reg[bit_idx] <= rx_ff2;
                    end
                    if (cnt == BAUD_DIV[19:0] - 20'd1) begin
                        cnt <= 20'd0;
                        if (bit_idx == 3'd7) begin
                            state <= S_STOP;
                        end else begin
                            bit_idx <= bit_idx + 3'd1;
                        end
                    end else begin
                        cnt <= cnt + 20'd1;
                    end
                end

                // Sample stop bit at mid-point; go idle regardless
                S_STOP: begin
                    if (cnt == BAUD_HALF[19:0]) begin
                        if (rx_ff2) begin
                            valid <= 1'b1;
                            data  <= shift_reg;
                        end else begin
                            frame_err <= 1'b1;
                        end
                        state <= S_IDLE;
                        cnt   <= 20'd0;
                    end else begin
                        cnt <= cnt + 20'd1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
