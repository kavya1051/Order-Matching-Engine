# FPGA High-Frequency Order Matching Engine — Architecture Specification

## 1. Executive Summary & Design Overview

This architecture specification details the implementation of a high-throughput, deterministic, sub-microsecond FPGA Order Matching Engine implemented in synthesizable Verilog-2001. The design targets a **100 MHz clock** (10.0 ns cycle period) on Xilinx Artix-7 FPGAs (Digilent Basys 3 `xc7a35tcpg236-1` and Digilent Nexys A7-100T `xc7a100tcsg324-1`).

The repository implements two swappable matching engine architectures selectable via the top-level parameter `ENGINE_SEL`:
1. **Sequential Baseline Engine (`ENGINE_SEL = 0`, `engine_seq.v`)**:
   - Reference implementation maintaining orders in an array scanned sequentially.
   - Requires $N+2 = 258$ cycles per search or insertion at `BOOK_DEPTH = 256`.
2. **Pipelined / Parallel Goal Engine (`ENGINE_SEL = 1`, `engine_pipe.v`)**:
   - 4-stage pipeline (`match_pipe.v`) with parallel sorted shift-register order books (`book_side_sorted.v`).
   - Achieves $O(1)$ constant-time insertion, $O(1)$ head deletion/update, and continuous **1 trade per clock cycle** throughput with forwarding enabled.

```mermaid
flowchart LR
    Host["Host PC / Client<br/>(me_host.c)"] <-->|"115200 Baud UART<br/>(11B Frame / 12B Trade)"| Top["fpga_top.v<br/>(Top-Level Integration)"]

    subgraph TopLevel ["fpga_top.v"]
        URX["uart_rx.v"] --> Parser["order_parser.v"]
        Parser -->|"0x04 BENCH_START"| BenchGen["bench_gen.v<br/>(16-bit LFSR)"]
        Parser --> InFIFO["sync_fifo.v<br/>(Input Buffer: 256 entries)"]
        BenchGen -.->|"100 MHz Stream"| InFIFO

        InFIFO --> EngineMux{ENGINE_SEL}

        subgraph SeqEng ["engine_seq (ENGINE_SEL=0)"]
            MatcherSeq["matcher_seq.v<br/>(Sequential FSM)"] <--> OBSeq["order_book.v<br/>(256-slot Array)"]
            MatcherSeq --> ECSeq["exec_commit.v"]
        end

        subgraph PipeEng ["engine_pipe (ENGINE_SEL=1)"]
            MatchPipe["match_pipe.v<br/>(4-Stage Pipeline)"] <--> BookB["book_side_sorted.v<br/>(BUY: 256 slots)"]
            MatchPipe <--> BookS["book_side_sorted.v<br/>(SELL: 256 slots)"]
            MatchPipe --> TradeFIFO["sync_fifo.v<br/>(Trade Decoupler: 64 entries)"]
        end

        EngineMux --> SeqEng
        EngineMux --> PipeEng

        TradeFIFO --> OutMux["trade_output.v<br/>(UART Serializer)"]
        SeqEng --> OutMux
        OutMux --> UTX["uart_tx.v"]

        Perf["perf_counters.v<br/>(Latency & Metrics)"]
    end
```

---

## 2. Pipelined Matching Engine Architecture (`rtl/pipe/`)

### 2.1 4-Stage Pipeline Microarchitecture (`match_pipe.v`)

The pipelined matcher decomposes order ingestion, quote comparison, execution arithmetic, and book commitment into four distinct, balanced pipeline stages operating at 100 MHz:

```mermaid
sequenceDiagram
    participant FIFO as Input FIFO (sync_fifo)
    participant P0 as Stage 0: Fetch & Decode (P0)
    participant P1 as Stage 1: Compare & Crossing (P1)
    participant P2 as Stage 2: Execute & Arithmetic (P2)
    participant P3 as Stage 3: Commit & Forward (P3)
    participant Book as Sorted Book (book_side_sorted)

    FIFO->>P0: Assert fifo_rd_en, latch {side, id, price, qty, ts, arr}
    P0->>P1: Register incoming order fields
    Book->>P1: Provide opposite best quote (opp_price, opp_qty, opp_id)
    Note over P1: Evaluate Crossing Condition:<br/>BUY: opp_price <= inc_price<br/>SELL: opp_price >= inc_price
    P1->>P2: Forward match flag, incoming & resting order records
    Note over P2: Compute Trade:<br/>trade_qty = min(inc_qty, opp_qty)<br/>new_rem = inc_qty - trade_qty<br/>new_res = opp_qty - trade_qty<br/>trade_price = opp_price
    P2->>P3: Pipeline stage register advance
    Note over P3: Book Commit & Output:<br/>1. Emit trade to trade_fifo<br/>2. If new_res == 0: pop_valid <= 1<br/>   Else: upd_valid <= 1, upd_qty <= new_res<br/>3. If new_rem > 0: Multi-match loop back to P1<br/>   Else: order_done <= 1
```

1. **Stage 0 — P0 (Fetch / Decode)**:
   - Evaluates `fifo_rd_en = !fifo_empty && !p0_valid && !looping_r`.
   - Consumes packed 97-bit order record: `{arrival_cycle[31:0], timestamp[15:0], qty[15:0], price[15:0], id[15:0], side}`.
   - Emits single-cycle pulse `order_accepted`.

2. **Stage 1 — P1 (Quote Comparison & Crossing Check)**:
   - Simultaneously reads the top of the opposite order book.
   - Evaluates crossing condition:
     $$\text{Cross}_{\text{BUY}} = (\text{sell\_head\_price} \le \text{buy\_price})$$
     $$\text{Cross}_{\text{SELL}} = (\text{buy\_head\_price} \ge \text{sell\_price})$$
   - Incorporates forwarding: when `FORWARDING == 1`, reads `next_head_*` from the opposite book to observe in-flight updates from P3 without stalling.

3. **Stage 2 — P2 (Execution / Arithmetic Datapath)**:
   - Registered arithmetic stage:
     $$\text{trade\_qty} = \min(\text{inc\_qty}, \text{res\_qty})$$
     $$\text{new\_incoming\_remaining} = \text{inc\_qty} - \text{trade\_qty}$$
     $$\text{new\_resting\_quantity} = \text{res\_qty} - \text{trade\_qty}$$
   - Latency calculation: $\text{latency} = \text{cycle\_cnt} - \text{arrival\_cycle}$ (saturating at `16'hFFFF`).
   - Assigns Buyer/Seller IDs based on incoming order side.

4. **Stage 3 — P3 (Commit / Book Update & Forwarding)**:
   - Enqueues executed trade into the internal 64-entry `sync_fifo`.
   - Commits resting book update:
     - If $\text{new\_res} = 0$: Asserts `pop_valid` (single-cycle removal of top slot).
     - If $\text{new\_res} > 0$: Asserts `upd_valid` with `upd_qty = new_res` (single-cycle in-place quantity update).
   - Handles incoming order disposition:
     - If $\text{new\_rem} = 0$: Match complete, asserts `order_done`, clears `looping_r`.
     - If $\text{new\_rem} > 0$: Order sweeps to the next price level. Sets `looping_r = 1` and reloads remainder into P1.
     - If order does not cross: Asserts `ins_valid` on own side to insert remainder in sorted order, asserts `order_done`.

---

## 3. Parallel Sorted Order Book (`book_side_sorted.v`)

To eliminate the $O(N)$ sequential scan bottleneck of the baseline design, `book_side_sorted.v` implements a **hardware-sorted shift register array** with 256 parallel comparators.

### 3.1 Structural Organization
- Storage: Array of 256 registers storing `{id[15:0], price[15:0], qty[15:0]}`.
- Ordering Invariant:
  - BUY side: Sorted descending by price ($\text{Price}_0 \ge \text{Price}_1 \ge \dots \ge \text{Price}_k$).
  - SELL side: Sorted ascending by price ($\text{Price}_0 \le \text{Price}_1 \le \dots \le \text{Price}_k$).
  - Time priority: For equal prices, earlier arrivals reside closer to index 0 (strict FIFO per price level).

### 3.2 Operations ($O(1)$ Constant-Time)
- **Insert (`ins_valid`)**:
  - All 256 comparators evaluate in parallel:
    $$\text{shift}[i] = (i \ge \text{target\_idx})$$
  - Slots at indices $i < \text{target\_idx}$ retain their values.
  - Slot at `target_idx` latches the incoming order.
  - Slots at indices $i > \text{target\_idx}$ shift down by one position ($i \leftarrow i - 1$).
  - If book count is already 256, `ins_rejected` pulses high, generating `ERR_BOOK_FULL` (code 6).
- **Pop Head (`pop_valid`)**:
  - Removes index 0. All active slots shift up by one ($i \leftarrow i + 1$).
- **Update Head (`upd_valid`)**:
  - Modifies `qty[0] <= upd_qty` in place without moving any other slots.

### 3.3 Combinational Forwarding View (`next_head_*`)
To prevent pipeline bubbles during consecutive matches, `book_side_sorted.v` exposes combinational `next_head_*` signals:
- If `pop_valid` is active on cycle $T$: `next_head_*` combinatorially reflects slot 1 (the upcoming head).
- If `upd_valid` is active on cycle $T$: `next_head_*` reflects slot 0 with `upd_qty`.
This allows the matcher in P1 to immediately evaluate against the next resting quote on the very next cycle without waiting for register write-back.

---

## 4. Hardware Hazard Handling & Forwarding Truth Table

| Hazard Condition | Forwarding Enabled (`FORWARDING=1`) | Forwarding Disabled (`FORWARDING=0`) |
| :--- | :--- | :--- |
| **RAW on Head Pop** | P1 reads `next_head_*` (slot 1 view). **0 stall cycles**. | P1 stalls until P3 commits. **2 stall cycles**. |
| **RAW on Head Update** | P1 reads `next_head_qty = upd_qty`. **0 stall cycles**. | P1 stalls until P3 commits. **2 stall cycles**. |
| **Multi-Trade Order Sweep** | Remainder loops directly from P3 to P1; opposite head forwarded. **1 trade / clock cycle**. | Pipeline drains and re-evaluates. **3 cycles / trade**. |
| **Trade FIFO Backpressure** | `!trade_ready` stalls P3, which backpressures P2, P1, and P0 cleanly. **0 lost trades**. | Same backpressure behaviour. |

---

## 5. Packet Protocols & Wire Formats

### 5.1 Host to FPGA Packets (Fixed 11 Bytes, Header `0xAA`)
```
+------+------+---------------+---------------+---------------+---------------+----------+
| 0xAA | Type | Order ID (16) |  Price (16)   | Quantity (16) | Timestamp(16) | Checksum |
| (1B) | (1B) |   [15:8][7:0] |   [15:8][7:0] |   [15:8][7:0] |   [15:8][7:0] |   (1B)   |
+------+------+---------------+---------------+---------------+---------------+----------+
```
- Types: `0x01` BUY, `0x02` SELL, `0x03` STATS_REQUEST, `0x04` BENCH_START.
- Checksum: `XOR(Byte[1] ^ Byte[2] ^ ... ^ Byte[9])`.

### 5.2 FPGA to Host Packets
1. **TRADE Packet (12 Bytes, Header `0x55`)**:
   - `0x55` | BuyID(2) | SellID(2) | Price(2) | Qty(2) | Latency(2) | Checksum(1)
   - Checksum: `XOR(Byte[1] ^ ... ^ Byte[10])`.
2. **STATS Packet (14 Bytes, Header `0x66`)**:
   - `0x66` | OrdersProcessed(4) | TradesExecuted(4) | ActiveCycles(4) | Checksum(1)
3. **STATS_EXT Packet (16 Bytes, Header `0x67`)**:
   - `0x67` | MinLatency(2) | MaxLatency(2) | SumLatency(4) | FIFOHWM(2) | OverflowCount(2) | DroppedErrors(2) | Checksum(1)
4. **ERROR Packet (5 Bytes, Header `0xEE`)**:
   - `0xEE` | ErrorCode(1) | OrderID(2) | Checksum(1)
   - Error Codes: `0x01` BAD_CHECKSUM, `0x02` INVALID_TYPE, `0x03` TIMEOUT, `0x04` ZERO_PRICE/QTY, `0x06` BOOK_FULL.
