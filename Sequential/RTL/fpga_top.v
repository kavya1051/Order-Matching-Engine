`include "me_defs.vh"

module fpga_top (
    input  wire       clk,
    input  wire       btn_rst_n,
    input  wire       uart_rx_pin,
    output wire       uart_tx_pin,
    output wire [7:0] led
);

    // 1.  Reset synchroniser
    // Global active-high synchronous reset buffered onto clock network
    (* buffer_type = "bufg" *) wire rst;

    reset_sync u_reset_sync (
        .clk      (clk),
        .btn_rst_n(btn_rst_n),
        .rst      (rst)
    );

 // 2.  UART RX  
    wire       rx_byte_valid;
    wire [7:0] rx_byte_data;
    wire       rx_frame_err;

    uart_rx u_uart_rx (
        .clk      (clk),
        .rst      (rst),
        .rx       (uart_rx_pin),
        .data     (rx_byte_data),
        .valid    (rx_byte_valid),
        .frame_err(rx_frame_err)
    );
 
endmodule