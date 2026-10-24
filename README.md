# Order-Matching-Engine
FPGA-Based Low-Latency Order Matching Engine  A Verilog-based FPGA project implementing a low-latency order matching engine with UART communication, order book management, price-time priority matching, trade execution, and performance monitoring. Includes RTL modules, testbenches, and FPGA pin constraints for simulation and hardware implementation.

### `order_book.v`
Implements the hardware order book with separate BUY and SELL storage arrays.

- Supports order insertion, best-order lookup, and quantity updates.
- Uses a sequential FSM to scan slots and select the best-priced order, with FIFO priority for ties.
- Tracks order counts, insertion sequence numbers, and book capacity.
