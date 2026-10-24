# Order-Matching-Engine
FPGA-Based Low-Latency Order Matching Engine  A Verilog-based FPGA project implementing a low-latency order matching engine with UART communication, order book management, price-time priority matching, trade execution, and performance monitoring. Includes RTL modules, testbenches, and FPGA pin constraints for simulation and hardware implementation.

### `order_parser.v`
Parses incoming UART bytes into BUY, SELL, and statistics-request packets.

- Validates packet checksums, packet types, and non-zero order prices and quantities.
- Handles incomplete packets using an inter-byte timeout and reports protocol errors.
- Outputs validated order details, arrival timestamps, and error signals to the matching engine.

### `me_defs.vh`
Defines the configurable system parameters, data widths, FIFO record layout, UART packet headers, packet types, error codes, and BUY/SELL side encodings used across the matching engine.

### `matcher_seq.v`
Implements the sequential order-matching controller using a finite state machine (FSM) with a pipelined trade-execution flow. It retrieves orders from the FIFO, searches the opposite side of the order book for the best price-time-priority match, handles partial and full fills, updates resting orders, inserts unfilled quantities, and reports trades, latency, and errors through dedicated interfaces.

### `order_book.v`
Implements the hardware order book with separate BUY and SELL storage arrays.

- Supports order insertion, best-order lookup, and quantity updates.
- Uses a sequential FSM to scan slots and select the best-priced order, with FIFO priority for ties.
- Tracks order counts, insertion sequence numbers, and book capacity.
