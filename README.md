# FPGA Low-Latency Order Matching Engine (OME)

An ultra-low-latency, synthesizable, lint-clean hardware Order Matching Engine (OME) in Verilog-2001 targeted for the **Digilent Nexys A7-100T FPGA** (AMD/Xilinx Artix-7 `XC7A100T-1CSG324C`).

The design implements a deterministic, price-time priority (FIFO tie-breaking) matching engine with a swappable core architecture: an advanced **4-stage pipelined engine with zero-cycle bypass forwarding** (capable of sustained 1 trade/cycle execution during book sweeps) and a **sequential baseline reference engine**. It includes parallel shift-register limit order books, a continuous 32-bit hardware cycle timebase (10 ns resolution at 100 MHz), an on-chip synthetic order generator for line-rate benchmarking, a real-time multiplexed 7-segment trade value display, and a full-featured host software suite over USB-UART.

---

## 1. System Architecture

```
                                      FPGA FABRIC (100 MHz System Clock)
 ┌────────────────────────────────────────────────────────────────────────────────────────────────────────┐
 │                                                                                                        │
 │   Host PC (USB-UART)                                                                                   │
 │          │ 11-byte Order Packet (0xAA)                                                                 │
 │          ▼                                                                                             │
 │   ┌──────────────┐         ┌────────────────────────┐                                                  │
 │   │   uart_rx    │         │       bench_gen        │ (On-Chip 100 MHz Synthetic LFSR Order Gen)       │
 │   └──────┬───────┘         └───────────┬────────────┘                                                  │
 │          │ byte_valid                  │ bench_wr_en                                                   │
 │          ▼                             │                                                               │
 │   ┌──────────────┐                     │                                                               │
 │   │ order_parser ├───────┐             │                                                               │
 │   └──────┬───────┘       │             │                                                               │
 │          │ ord_valid     │             │                                                               │
 │          ▼               │             │                                                               │
 │   ┌──────────────┐       │             │                                                               │
 │   │  sync_fifo   │◄──────┴─────────────┘                                                               │
 │   │ (Input FWFT) │                                                                                     │
 │   └──────┬───────┘                                                                                     │
 │          │ rd_data [97-bit Record]                                                                     │
 │          ▼                                                                                             │
 │   ┌────────────────────────────────────────────────────────────────────────────────────────────────┐   │
 │   │ MATCHING CORE (ENGINE_SEL: 1 = Pipelined [engine_pipe], 0 = Sequential [engine_seq])           │   │
 │   │                                                                                                │   │
 │   │  ┌──────────────┐      ┌─────────────────────────┐      ┌──────────────┐      ┌─────────────┐  │   │
 │   │  │   Stage P0   │ ───► │        Stage P1         │ ───► │   Stage P2   │ ───► │  Stage P3   │  │   │
 │   │  │ Fetch/Decode │      │     Compare/Select      │      │   Execute    │      │   Commit    │  │   │
 │   │  └──────────────┘      └────────────┬────────────┘      └──────────────┘      └──────┬──────┘  │   │
 │   │                             ▲       │                                                │         │   │
 │   │                             │       │                                                │         │   │
 │   │        0-Cycle Forwarding   └───────┴────────────────────────────────────────────────┘         │   │
 │   │        Bypass Link                  │                                                          │   │
 │   │                                     ▼                                                          │   │
 │   │                        ┌─────────────────────────┐                                             │   │
 │   │                        │ Parallel Sorted Books   │ (16 Slots/Side, Price-Time Priority)        │   │
 │   │                        │  - book_side_sorted BUY │ 0-cycle best order head lookup              │   │
 │   │                        │  - book_side_sorted SELL│ 1-cycle insert / pop / in-place update      │   │
 │   │                        └─────────────────────────┘                                             │   │
 │   └──────────────────────────────────────────────┬─────────────────────────────────────────────────┘   │
 │                                                  │ trade_valid, trade_data                             │
 │                                                  ▼                                                     │
 │                                     ┌─────────────────────────┐                                        │
 │                                     │       trade_fifo        │ (64-entry Trade Decoupling Buffer)     │
 │                                     └────────────┬────────────┘                                        │
 │                                                  │                                                     │
 │          ┌───────────────────────────────────────┼─────────────────────────────────────────┐           │
 │          ▼                                       ▼                                         ▼           │
 │   ┌──────────────┐                        ┌──────────────┐                          ┌──────────────┐   │
 │   │perf_counters │                        │ trade_output │                          │seg7_control  │   │
 │   │ - 32b Cyc HW │                        │ Serializer   │                          │ Double Dabble│   │
 │   │ - Active Cyc │                        │ TRADE > ERROR│                          │ BCD to 8-Dig │   │
 │   │ - Orders/Trd │                        │ > STATS/STAT │                          │ Display      │   │
 │   └──────┬───────┘                        └──────┬───────┘                          └──────┬───────┘   │
 │          │                                       │ tx_data                                 │           │
 │          │                                       ▼                                         ▼           │
 │          │                                ┌──────────────┐                          8x 7-Segment       │
 │          │                                │   uart_tx    │                          Cathodes & Anodes  │
 │          │                                └──────┬───────┘                          (Trade Value BCD)  │
 │          │                                       │                                                     │
 └──────────┼───────────────────────────────────────┼─────────────────────────────────────────────────────┘
            │                                       ▼
            │                         Host PC (USB-UART / 115200 Baud)
            │                           - TRADE:     14 Bytes (0x55) [With 32-bit HW Latency]
            │                           - STATS:     14 Bytes (0x66)
            │                           - STATS_EXT: 16 Bytes (0x67)
            │                           - STATUS:    10 Bytes (0x77)
            │                           - ERROR:      5 Bytes (0xEE)
```

---

## 2. Project Directory Structure

```
.
├── rtl/                                # Verilog-2001 Synthesizable RTL Modules
│   ├── me_defs.vh                      # Global constants, widths, packet opcodes, error codes
│   ├── fpga_top.v                      # Top-level integration (pins, debouncers, switches, display)
│   ├── reset_sync.v                    # Dual-FF async-assert / sync-release reset synchronizer
│   ├── uart_rx.v                       # 8N1 UART receiver with 16x oversampling & framing check
│   ├── uart_tx.v                       # 8N1 UART transmitter with 10-bit framing shift register
│   ├── order_parser.v                  # 11-byte binary packet parser FSM with ~1 ms watchdog
│   ├── sync_fifo.v                     # Parameterized First-Word Fall-Through (FWFT) FIFO buffer
│   ├── perf_counters.v                 # 32-bit hardware cycle timebase and throughput telemetry
│   ├── trade_output.v                  # Priority packet serializer (TRADE > ERROR > STATS)
│   ├── seg7_controller.v               # Double Dabble binary-to-BCD 8-digit 7-segment driver
│   ├── engine_seq.v                    # Sequential matching engine top wrapper
│   ├── matcher_seq.v                   # Multi-cycle sequential matching FSM
│   ├── order_book.v                    # Linear-scan order book (sequential baseline)
│   ├── exec_commit.v                   # Trade math and remainder generation unit
│   └── pipe/                           # High-Performance Pipelined Engine Core
│       ├── book_side_sorted.v          # 16-entry parallel shift-register sorted order book
│       ├── match_pipe.v                # 4-stage pipelined matching core with bypass forwarding
│       ├── engine_pipe.v               # Top-level pipelined engine wrapper & trade FIFO
│       └── bench_gen.v                 # Line-rate on-chip deterministic LFSR order generator
├── constraints/
│   ├── nexys_a7_100t.xdc               # Physical constraints & pin map for Digilent Nexys A7-100T
│   ├── basys3.xdc                      # Physical constraints for Digilent Basys 3
│   └── fpga_top.xdc                    # Default top-level constraints
├── reports/
│   ├── synth_pipe_timing.rpt           # Vivado post-synthesis timing report
│   └── synth_pipe_utilization.rpt      # Vivado post-synthesis resource utilization report
├── docs/
│   ├── architecture.md                 # Detailed microarchitectural documentation
│   └── comparison.md                   # Sequential vs. Pipelined quantitative comparison
├── tb/                                 # Verification Testbenches
│   ├── fpga_top_tb.v                   # Full-system end-to-end integration testbench
│   ├── ome_stress_tb.v                 # High-load stress testbench
│   ├── system/fpga_top_system_tb.v     # Extended system regression testbench
│   ├── unit/                           # Module-level unit testbenches
│   │   ├── book_side_sorted_tb.v       # Sorted book priority, pop, in-place update verification
│   │   ├── match_pipe_tb.v             # Match pipeline stages, hazard stalls, forwarding verification
│   │   ├── engine_pipe_tb.v            # Pipelined engine trade generation & FIFO decoupling
│   │   ├── engine_equiv_tb.v           # Equivalence checking: Pipelined vs. Sequential engine
│   │   ├── bench_gen_tb.v              # LFSR pseudo-random order generation verification
│   │   ├── order_parser_tb.v           # Checksum, packet validation, and inter-byte timeout
│   │   ├── perf_counters_tb.v          # 32-bit latency stamping and throughput counters
│   │   ├── trade_output_tb.v           # Packet prioritization and UART handshaking
│   │   ├── reset_sync_tb.v             # Async assert / sync release timing verification
│   │   ├── sync_fifo_tb.v              # FWFT timing, overflow, and concurrent read/write
│   │   └── uart_loopback_tb.v          # Serial loopback and baud timing verification
│   └── vectors/                        # Pre-generated golden simulation vectors (hex)
├── host/                               # C Host Software & Automated Hardware Test Harness
│   ├── me_protocol.h                   # Host packet structures, opcodes, and bitfield definitions
│   ├── me_test_suite.c                 # Automated 100-case regression suite (Categories A–J)
│   ├── trade_client.c                  # Interactive trading CLI, smoke tests, and latency bench
│   ├── me_interactive.c                # ANSI terminal live-book trading console
│   ├── me_reset_test.c                 # Dedicated order book reset & recovery test harness
│   ├── me_host.c                       # Golden software reference matching engine
│   └── build.bat                       # Automated GCC build script for host binaries
├── scripts/                            # Automation Scripts
│   ├── build_bitstream.tcl             # Vivado non-project batch synthesis & bitstream script
│   ├── program_fpga.tcl                # Vivado Hardware Manager JTAG programming script
│   ├── run_all.ps1                     # PowerShell master regression test suite runner
│   ├── run_all.py                      # Python master regression test suite runner
│   ├── run_all.sh                      # Bash master regression test suite runner
│   ├── run_all.bat                     # Windows batch master regression test suite runner
│   ├── synth_compare.tcl               # Comparative synthesis script (Sequential vs. Pipelined)
│   ├── synth_pipe.tcl                  # Vivado synthesis script (Pipelined engine)
│   ├── synth_seq.tcl                   # Vivado synthesis script (Sequential engine)
│   └── check_timing_16.tcl             # Static timing analysis & slack verification script
└── README.md                           # Project documentation
```

---

## 3. Module Brief & Technical Overview

### 3.1 RTL Core Modules (`rtl/`)

| Module | File | Description |
|---|---|---|
| **`fpga_top`** | [`rtl/fpga_top.v`](rtl/fpga_top.v) | System top-level integration. Instantiates clock/reset synchronization, debouncers, UART transceivers, parser, input FIFO, matching engine, performance counters, trade serializer, 7-segment display, and maps 16 board LEDs and switches. |
| **`me_defs.vh`** | [`rtl/me_defs.vh`](rtl/me_defs.vh) | Global parameter header: defines clock frequency (100 MHz), baud rate (115,200), field bit-widths (`ID_W`=16, `PRICE_W`=16, `QTY_W`=16, `CYC_W`=32), packet opcodes (`0xAA`, `0x55`, `0x66`, `0x67`, `0x77`, `0xEE`), and error codes. |
| **`reset_sync`** | [`rtl/reset_sync.v`](rtl/reset_sync.v) | Dual-FF reset synchronizer. Asserts `rst` asynchronously upon pressing active-low `btn_rst_n` (CPU_RESETN) and deasserts synchronously with the 100 MHz clock edge after 2 clock cycles. |
| **`uart_rx`** | [`rtl/uart_rx.v`](rtl/uart_rx.v) | 8N1 UART receiver. Employs a 2-FF metastability synchronizer on the input wire, 16x baud rate clock division, mid-bit sample centering (434 cycles at 100 MHz/115200 baud), and start/stop bit validation. |
| **`uart_tx`** | [`rtl/uart_tx.v`](rtl/uart_tx.v) | 8N1 UART transmitter. Generates 10-bit serial framing `{1'b1, data[7:0], 1'b0}` at 115,200 baud with a 20-bit baud counter and transmit busy interlocking. |
| **`order_parser`** | [`rtl/order_parser.v`](rtl/order_parser.v) | 11-byte packet parsing FSM. Validates header `0xAA`, checks XOR checksum over bytes 1..9, parses order type (BUY, SELL, STATS, STATUS, BENCH), enqueues valid orders to the input FIFO, and enforces a ~1 ms inter-byte timeout watchdog. |
| **`sync_fifo`** | [`rtl/sync_fifo.v`](rtl/sync_fifo.v) | Fully synchronous circular dual-pointer First-Word Fall-Through (FWFT) FIFO. Decouples input bursts from the matching engine and trade output. |
| **`perf_counters`**| [`rtl/perf_counters.v`](rtl/perf_counters.v) | Hardware telemetry unit: free-running 32-bit cycle counter (100 MHz / 10 ns ticks), active matching cycle counter, cumulative processed orders and executed trades counters, and snapshot registers for atomic stats reporting. |
| **`trade_output`** | [`rtl/trade_output.v`](rtl/trade_output.v) | Multi-packet serializer with strict priority arbiter (`TRADE` > `ERROR` > `STATS` > `STATUS`). Features an internal 8-entry FIFO for asynchronous error reporting without dropping packets. |
| **`seg7_controller`**| [`rtl/seg7_controller.v`](rtl/seg7_controller.v)| Hardware 7-segment display driver. Implements the 32-step Double Dabble algorithm to convert binary trade value ($Price \times Qty$) into 8 BCD digits, performs leading-zero blanking, and refreshes the digits at ~250 Hz. |
| **`engine_seq`** / **`matcher_seq`** | [`rtl/engine_seq.v`](rtl/engine_seq.v) | Baseline sequential matching engine implementing multi-cycle search, price comparison, trade generation, and linear order book updates. |
| **`order_book`** | [`rtl/order_book.v`](rtl/order_book.v) | 16-slot linear array order book used by the sequential baseline engine. |
| **`exec_commit`** | [`rtl/exec_commit.v`](rtl/exec_commit.v) | Registered execution commit datapath calculating minimum fill quantity, remaining balance, and trade execution flags. |
---

### 3.2 High-Performance Pipelined Engine Core (`rtl/pipe/`)

| Module | File | Description |
|---|---|---|
| **`book_side_sorted`** | [`rtl/pipe/book_side_sorted.v`](rtl/pipe/book_side_sorted.v) | 16-entry parallel shift-register sorted limit order book. Maintains strict price-time priority dynamically. Slot 0 is always the best price (highest BUY, lowest SELL), allowing **0-cycle combinatorial best-order lookup**. Supports **1-cycle parallel insertion**, **1-cycle head pop**, and **1-cycle in-place head quantity update**. |
| **`match_pipe`** | [`rtl/pipe/match_pipe.v`](rtl/pipe/match_pipe.v) | 4-stage pipelined matching core:<br>• **P0 (Fetch/Decode)**: Pops order record from input FIFO, unpacks fields.<br>• **P1 (Compare/Select)**: Evaluates crossing condition against opposite book head with zero-cycle forwarding bypass.<br>• **P2 (Execute)**: Computes fill quantity $\min(Q_{in}, Q_{head})$, remaining quantities, and computes hardware latency.<br>• **P3 (Commit)**: Updates/pops resting order, commits trade event, and re-inserts remainder to book. Supports sustained **1 trade/cycle execution** in multi-match loop. |
| **`engine_pipe`** | [`rtl/pipe/engine_pipe.v`](rtl/pipe/engine_pipe.v) | Top-level pipelined matching engine wrapper. Instantiates two sorted books (BUY and SELL), the 4-stage `match_pipe`, hazard detection, and a 64-entry trade FIFO to decouple matching throughput from serial transmission. |
| **`bench_gen`** | [`rtl/pipe/bench_gen.v`](rtl/pipe/bench_gen.v) | On-chip hardware benchmark generator. Uses a 16-bit Fibonacci Galois LFSR to pump synthetic orders directly into the input FIFO at the full 100 MHz clock rate, enabling wire-speed stress testing independent of the UART link. |

---

### 3.3 Host Software Modules (`host/`)

Module | File | Description |
|---|---|---|
| **`me_protocol.h`** | [`host/me_protocol.h`](host/me_protocol.h) | Shared host C definitions: binary packet structures, endianness byte-swapping macros, packet opcodes, error codes, and serial communication defaults. |
| **`me_test_suite`** | [`host/me_test_suite.c`](host/me_test_suite.c) | Master automated hardware verification harness containing 100 comprehensive test cases divided into Categories A through J (Sanity, Basic Matching, Price/Time Priority, Partial Fills, Sweeps, Bursts, Hazards, Telemetry). Provides microsecond-accurate RTT and hardware cycle latency analysis. |
| **`trade_client`** | [`host/trade_client.c`](host/trade_client.c) | Multi-purpose host utility: automated 6-step hardware smoke test, live high-throughput order generator (`--bench <count>`), and interactive command-line trading shell. |
| **`me_interactive`** | [`host/me_interactive.c`](host/me_interactive.c) | Interactive terminal console providing ANSI color-coded real-time order book ladders (Bids vs. Asks), manual order dispatch, and trade execution tickers. |
| **`me_reset_test`** | [`host/me_reset_test.c`](host/me_reset_test.c) | Dedicated test utility verifying order book reset (`btn_book_rst`) behavior, ensuring the book cleanly flushes while preserving communication channels. |
| **`me_host`** | [`host/me_host.c`](host/me_host.c) | Golden software reference matching engine. Runs algorithmic self-tests and generates deterministic hex test vectors for simulation. |

---

## 4. Binary Packet Protocol (Big-Endian)

### 4.1 Host to FPGA Order Packet (11 Bytes)

```
Byte 0      Byte 1      Byte 2..3       Byte 4..5       Byte 6..7       Byte 8..9       Byte 10
┌───────────┬───────────┬───────────────┬───────────────┬───────────────┬───────────────┬───────────┐
│   0xAA    │   Type    │   Order ID    │     Price     │   Quantity    │   Timestamp   │ Checksum  │
└───────────┴───────────┴───────────────┴───────────────┴───────────────┴───────────────┴───────────┘
```
- **Header (`0xAA`)**: Synchronization marker.
- **Type**: `0x01` = BUY Order, `0x02` = SELL Order, `0x03` = STATS Request, `0x05` = STATUS Request.
- **Order ID / Price / Qty / Timestamp**: 16-bit unsigned integers (big-endian network order).
- **Checksum**: Bitwise XOR of bytes 1 through 9:
  $$\text{Checksum} = \bigoplus_{i=1}^{9} \text{Byte}[i]$$

---

### 4.2 FPGA to Host Response Packets

#### TRADE Packet (14 Bytes) — Emitted upon matching execution
```
Byte 0   Byte 1..2   Byte 3..4   Byte 5..6   Byte 7..8   Byte 9..12           Byte 13
┌────────┬───────────┬───────────┬───────────┬───────────┬────────────────────┬──────────┐
│  0x55  │  Buy ID   │  Sell ID  │   Price   │ Quantity  │ Latency (32b cyc)  │ Checksum │
└────────┴───────────┴───────────┴───────────┴───────────┴────────────────────┴──────────┘
```
*Note: `Latency` is a full 32-bit hardware cycle count (10 ns per tick at 100 MHz).*

#### STATS Packet (14 Bytes) — Emitted upon STATS_REQ (`0x03`)
```
Byte 0   Byte 1..4           Byte 5..8           Byte 9..12          Byte 13
┌────────┬───────────────────┬───────────────────┬───────────────────┬──────────┐
│  0x66  │ Orders Processed  │  Trades Executed  │   Active Cycles   │ Checksum │
└────────┴───────────────────┴───────────────────┴───────────────────┴──────────┘
```
#### STATS_EXT Packet (16 Bytes) — Extended Telemetry Packet (`0x67`)
```
Byte 0   Byte 1..4           Byte 5..8           Byte 9..12          Byte 13..14     Byte 15
┌────────┬───────────────────┬───────────────────┬───────────────────┬───────────────┬──────────┐
│  0x67  │ Orders Processed  │  Trades Executed  │   Active Cycles   │ FIFO / Drops  │ Checksum │
└────────┴───────────────────┴───────────────────┴───────────────────┴───────────────┴──────────┘
```

#### STATUS Packet (10 Bytes) — Emitted upon STATUS_REQ (`0x05`)
```
Byte 0   Byte 1..2   Byte 3      Byte 4      Byte 5      Byte 6..7    Byte 8..9       
┌────────┬───────────┬───────────┬───────────┬───────────┬────────────┬──────────┐
│  0x77  │ Switches  │ Batch Num │ Empty Bits│ Stall Flg │ Active Bids│ Checksum │
└────────┴───────────┴───────────┴───────────┴───────────┴────────────┴──────────┘
```

#### ERROR Packet (5 Bytes) — Emitted on invalid conditions
```
Byte 0   Byte 1       Byte 2..3   Byte 4
┌────────┬────────────┬───────────┬──────────┐
│  0xEE  │ Error Code │ Order ID  │ Checksum │
└────────┴────────────┴───────────┴──────────┘
```

#### Error Code Dictionary:
- `1` : **Bad Checksum** — XOR check failed.
- `2` : **Invalid Packet Type** — Unknown opcode received.
- `3` : **Zero Price or Quantity** — Limit orders must specify price > 0 and qty > 0.
- `4` : **Inter-Byte Timeout** — Gap between consecutive bytes exceeded ~1 ms (100,000 cycles).
- `5` : **Input FIFO Overflow** — Burst rate exceeded FIFO capacity (256 orders).
- `6` : **Order Book Full** — Resting order rejected because book reached 16 levels.

---

## 5. Latency & Throughput Metrics

The system distinguishes between **Hardware Core Metrics** and **Host End-to-End Metrics**:

```
                       HOST PC                                             FPGA
┌───────────────────────────────────────────────────┐       ┌─────────────────────────────────┐
│                                                   │       │                                 │
│  [Send Order] ─────── UART TX (11 Bytes) ─────────┼──────►│ [Order Parser]                  │
│       │                                           │       │       │                         │
│       │                                           │       │   [Input FIFO Enqueue]  <─── t0 │
│       │ Host Round-Trip Time (RTT)                │       │       │                         │
│       │ (≈ 2.1 ms bounded by UART)                │       │   [Matching Pipeline]           │
│       │                                           │       │       │                         │
│       │                                           │       │   [Trade Commit Pulse]  <─── t1 │
│       │                                           │       │       │ (HW Latency = t1 - t0)  │
│  [Recv Trade] ◄────── UART RX (14 Bytes) ─────────┼───────┤   [Trade Output Serializer]     │
│                                                   │       │                                 │
└───────────────────────────────────────────────────┘       └─────────────────────────────────┘
```

### 1. Pure Hardware Core Latency ($L_{core}$)
- Measured inside the FPGA fabric using the continuous 32-bit 100 MHz timebase.
- Stamped from the clock cycle an order enters the input FIFO to the cycle the trade commits in Stage P3.
- **Typical Pipelined Matching Latency**: **3 to 7 clock cycles (30 ns to 70 ns)**.
- **Multi-match sweep latency**: **1 clock cycle per additional fill (10 ns)** with forwarding enabled.

### 2. Pure Hardware Core Throughput ($TP_{core}$)
- Measures the capacity of the pipeline processing orders when buffered in the FIFO:
  $$TP_{core} = \frac{N_{orders}}{C_{active} \times 10\text{ ns}} = \frac{N_{orders}}{C_{active}} \times 100\text{ MOPS}$$
- Sustained pipeline throughput: **4.0 to 5.0+ Million Orders/sec (MOPS)**. Peak burst rate: **100 MOPS (1 order/cycle)**.

### 3. End-to-End System Throughput ($TP_{sys}$)
- Governed by the serial physical layer at 115,200 baud:
  - Host order packet: 11 bytes $\times$ 10 bit-times = 955 $\mu$s.
  - FPGA trade packet: 14 bytes $\times$ 10 bit-times = 1,215 $\mu$s.
  - Sustained full duplex rate: **$\approx 1,047$ orders/second**.

---

## 6. Compilation Instructions

### Prerequisites
- **FPGA Toolchain**: AMD/Xilinx Vivado Design Suite (2020.2 or newer, including 2025.2). Ensure `vivado`, `xvlog`, `xelab`, and `xsim` are available on your system `PATH`.
- **C Compiler**: GCC (MinGW-w64 on Windows, or standard GCC on Linux).
- **Scripting**: Python 3.8+ or PowerShell 5.1+.

---

### 6.1 Compiling the Host Software Binaries

From the repository root, compile the C client tools using the provided batch script or GCC directly:

```powershell
# Option A: Using the build script
.\host\build.bat

# Option B: Manual compilation via GCC (Windows MinGW)
gcc -O2 -Wall host/trade_client.c   -o host/trade_client.exe
gcc -O2 -Wall host/me_test_suite.c  -o host/me_test_suite.exe
gcc -O2 -Wall host/me_interactive.c -o host/me_interactive.exe
gcc -O2 -Wall host/me_reset_test.c  -o host/me_reset_test.exe
gcc -O2 -Wall host/me_host.c        -o host/me_host.exe
```

---

### 6.2 Running RTL Simulation Testbenches

#### Automated Full Regression Suite
Execute all unit and top-level integration testbenches in Vivado Simulator:

```powershell
# Run using PowerShell
powershell -ExecutionPolicy Bypass -File .\scripts\run_all.ps1

# Or run using Python
python .\scripts\run_all.py
```

#### Running the Dedicated 22-Cycle Timing Diagram Testbench
To simulate the 22-cycle, 20-signal waveform testbench (`tb/fpga_top_timing_tb.v`) and output a `.vcd` file:

```powershell
# 1. Compile design and testbench
xvlog -i rtl -i rtl/pipe rtl/reset_sync.v rtl/uart_rx.v rtl/uart_tx.v rtl/order_parser.v rtl/sync_fifo.v rtl/order_book.v rtl/matcher_seq.v rtl/exec_commit.v rtl/engine_seq.v rtl/pipe/book_side_sorted.v rtl/pipe/match_pipe.v rtl/pipe/engine_pipe.v rtl/pipe/bench_gen.v rtl/perf_counters.v rtl/trade_output.v rtl/seg7_controller.v rtl/fpga_top.v tb/fpga_top_timing_tb.v

# 2. Elaborate snapshot
xelab -timescale 1ns/1ps -top fpga_top_timing_tb -snapshot snap_timing

# 3. Simulate and generate VCD
xsim snap_timing -R
```

---

### 6.3 Synthesizing and Generating Bitstream (`fpga_top.bit`)

To synthesize the design, place and route, run static timing verification (target 100 MHz), and generate `fpga_top.bit`:

```powershell
# Run the automated 1-click batch script
.\build_bitstream.bat
```

*Or run Vivado non-project mode directly from the command line:*
```powershell
vivado -mode batch -source scripts/build_bitstream.tcl
```
Upon completion:
- Bitstream file generated at root: `fpga_top.bit`.
- Timing, utilization, and power reports placed in `vivado_output/reports/`.
- Timing status: **Positive slack achieved ($WNS \ge +0.32\text{ ns}$ at 100 MHz)**.

---

## 7. Hardware Execution & Verification Steps

### Step 1: Connect and Program the Nexys A7 FPGA
1. Connect the micro-USB cable to port **J6 (`PROG / UART`)** of the Digilent Nexys A7-100T.
2. Turn ON the power slide switch (SW16, bottom-left of the board).
3. Program the FPGA fabric with the compiled bitstream:
   ```powershell
   .\program_fpga.bat
   ```
   *(Or via Vivado: `vivado -mode batch -source scripts/program_fpga.tcl`)*
4. **Inspect Initial Board Status**:
   - `LED 13` toggles at ~6 Hz (system heartbeat confirming the 100 MHz clock is active).
   - `LED 10` (BUY book) and `LED 11` (SELL book) are OFF (books empty).
   - 7-Segment display shows `0` with leading digits cleanly blanked.

---

### Step 2: Identify the FPGA Serial COM Port
In Windows PowerShell, check the active COM port assigned to the CP2105 USB-UART bridge:
```powershell
Get-CimInstance Win32_SerialPort | Select-Object DeviceID, Description
```
*(Example: `COM4`)*

---

### Step 3: Run the Master 100-Case Integration Test Suite
Verify hardware protocol compliance, order book priority, partial fills, sweeps, and latency:

```powershell
# Run live against the connected FPGA board:
.\host\me_test_suite.exe --port COM4

# Or run offline self-test (validates software reference model without hardware):
.\host\me_test_suite.exe --selftest

# Run a specific test category or individual test:
.\host\me_test_suite.exe --port COM4 --test F07
```

**Test Suite Coverage Summary:**
- **Category A (A01–A08)**: Checksum corruptions, invalid packet opcodes, zero price/quantity, inter-byte timeouts.
- **Category B (B01–B12)**: Single-order passive resting, order book depth accumulation, boundary prices.
- **Category C (C01–C12)**: Basic matching, exact price crossing, multi-lot identical executions.
- **Category D (D01–D08)**: Price priority enforcement (higher bids match before lower bids, lower asks match before higher asks).
- **Category E (E01–E08)**: Time priority (FIFO) tie-breaking at identical price levels.
- **Category F (F01–F14)**: Rapid partial fills, aggressive remainders, resting balance re-crosses.
- **Category G (G01–G10)**: Multi-level book sweeps (single aggressive order sweeping multiple resting levels).
- **Category H (H01–H10)**: Rapid burst injections testing FWFT input FIFO throughput.
- **Category I (I01–I08)**: Read-After-Write (RAW) pipeline hazards and zero-cycle forwarding validation.
- **Category J (J01–J10)**: Hardware book resets, switch telemetry, and performance counter verification.

---

### Step 4: Interactive Manual Trading Shell
To manually enter custom orders from a live CLI and observe real-time book updates:

```powershell
.\host\me_interactive.exe COM4
```
**Interactive Commands:**
- `b <id> <price> <qty>` — Enter a BUY limit order (e.g., `b 101 150 10`)
- `s <id> <price> <qty>` — Enter a SELL limit order (e.g., `s 102 150 10`)
- `stats` — Query live hardware performance counters
- `status` — Read back board switch positions and book states
- `clear` — Send book clear request
- `help` / `quit` — Display manual or exit

---

### Step 5: High-Throughput Latency Benchmark
To measure physical USB-UART round-trip time and internal hardware execution latency:

```powershell
.\host\trade_client.exe COM4 --bench 100
```
Outputs:
- Monotonic hardware cycle latency per trade (in clock cycles and nanoseconds).
- Host round-trip latency (RTT in milliseconds).
- Sustained end-to-end orders processed per second.

---

### Step 6: Hardware Controls & Board Telemetry

| Control / Peripheral | Physical Location | Function |
|---|---|---|
| **`btn_rst_n`** | Red push button (`C12`, `CPU_RESETN`) | **Full System Reset**: Clears FIFOs, resets matching engine, resets UART, flushes order books, zeroes performance counters. |
| **`btn_book_rst`**| Center push button (`N17`, `btnC`) | **Order Book Flush**: Clears resting BUY and SELL books immediately while keeping UART transceivers and FIFOs running. |
| **`btn_stall`** | Down push button (`P18`, `btnD`) | **Manual Pause/Stall**: Halts the matching engine while pressed. |
| **`sw[15]`** | Top-left slide switch (`V10`) | **Hardware STALL Switch**: When ON (`1`), freezes matching engine pipeline; decimal point on 7-segment display lights up. |
| **`sw[9:0]`** | Slide switches (`J15`..`U8`) | **Benchmark Batch Selection**: Selects predefined on-chip test patterns (0 to 9). |
| **7-Segment Display**| 8-digit display (center) | Displays the **monetary value of the last executed trade** ($Price \times Qty$) in decimal BCD format. |
| **`LED 15`** | Green LED (`V11`) | Engine Stalled Indicator (lights when `sw[15]` or `btn_stall` is active). |
| **`LED 14`** | Green LED (`V12`) | Book Reset Indicator (flashes when book reset is pulsed). |
| **`LED 13`** | Green LED (`V14`) | Heartbeat LED (blinks at ~6 Hz to indicate healthy 100 MHz system clock). |
| **`LED 12`** | Green LED (`V15`) | Input FIFO Non-Empty indicator. |
| **`LED 11`** | Green LED (`T16`) | SELL Book Non-Empty indicator (lights when asks are resting). |
| **`LED 10`** | Green LED (`U14`) | BUY Book Non-Empty indicator (lights when bids are resting). |
| **`LED 9..0`** | Green LEDs (`H17`..`T15`)| Mirrors status of batch switches `sw[9:0]`. |

---

## 8. Board Pin Mapping Table (Nexys A7-100T)

| Signal Name | Port Mode | FPGA Pin | I/O Standard | Description |
|---|---|---|---|---|
| `clk` | Input | `E3` | LVCMOS33 | 100 MHz system oscillator |
| `btn_rst_n` | Input | `C12` | LVCMOS33 | CPU_RESETN red push button (active-low) |
| `btn_book_rst` | Input | `N17` | LVCMOS33 | Center button btnC (book reset) |
| `btn_stall` | Input | `P18` | LVCMOS33 | Down button btnD (engine stall) |
| `sw[15:0]` | Input | `V10`..`J15`| LVCMOS33 | 16 slide switches (batch select & stall) |
| `uart_rx_pin` | Input | `C4` | LVCMOS33 | USB-UART bridge RXD (Host -> FPGA) |
| `uart_tx_pin` | Output | `D4` | LVCMOS33 | USB-UART bridge TXD (FPGA -> Host) |
| `led[15:0]` | Output | `V11`..`H17`| LVCMOS33 | 16 diagnostic and status LEDs |
| `seg[6:0]` | Output | `T10`..`L18`| LVCMOS33 | 7-segment display cathodes (ca..cg, active-low) |
| `dp` | Output | `H15` | LVCMOS33 | 7-segment decimal point (active-low stall flag) |
| `an[7:0]` | Output | `U13`..`J17`| LVCMOS33 | 7-segment digit enable anodes (active-low) |

---

## 9. License & Attribution

Developed for high-frequency trading research and FPGA hardware acceleration. Designed for educational, benchmark, and commercial prototyping on AMD/Xilinx 7-Series FPGAs.
