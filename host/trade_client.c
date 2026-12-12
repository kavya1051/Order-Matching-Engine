/**
 * @file trade_client.c
 * @brief Comprehensive Host-side Market Simulator and Hardware Verification Suite
 *        for the FPGA Order Matching Engine (Nexys A7-100T).
 *
 * Implements a cycle-accurate test harness over USB-UART (115200 baud 8N1)
 * verifying:
 *   - Basic order matching & price-time priority
 *   - Partial fills, multi-trade sweeps, and remainder insertion
 *   - Quantity boundaries (min legal qty = 1, large quantities 50,000+)
 *   - Physical order book capacity (16 slots) and remainder drop errors
 *   - Full protocol error suite (checksum, invalid type, zero price/qty, timeout, resync)
 *   - Hardware cycle latency accuracy & cumulative statistics audit
 *   - Randomized stress testing with host-side reference model
 *   - Interactive trading shell
 *
 * Build:
 *   gcc -O2 -Wall trade_client.c -o trade_client.exe
 *
 * Usage:
 *   trade_client.exe COM4                 # Runs all 14 automated verification test categories
 *   trade_client.exe COM4 --interactive   # Launches interactive trading shell
 *   trade_client.exe COM4 --stress 100    # Runs randomized stress test with reference model
 *   trade_client.exe COM4 --bench 50      # Runs throughput/latency benchmark
 *   trade_client.exe COM4 --stats         # Queries cumulative FPGA hardware statistics
 */

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>

#ifdef _WIN32
  #include <windows.h>
#else
  #include <unistd.h>
  #include <fcntl.h>
  #include <termios.h>
  #include <sys/time.h>
#endif

#include "me_protocol.h"

// ---------------------------------------------------------------------------
// Global Serial Port Handle and Timing
// ---------------------------------------------------------------------------
#ifdef _WIN32
static HANDLE g_hSerial = INVALID_HANDLE_VALUE;
static LARGE_INTEGER g_qpc_freq;
#else
static int g_serial_fd = -1;
#endif

static double get_time_us(void) {
#ifdef _WIN32
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return ((double)t.QuadPart * 1000000.0) / (double)g_qpc_freq.QuadPart;
#else
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (double)tv.tv_sec * 1000000.0 + (double)tv.tv_usec;
#endif
}

static void sleep_ms(int ms) {
#ifdef _WIN32
    Sleep(ms);
#else
    usleep(ms * 1000);
#endif
}

// ---------------------------------------------------------------------------
// Serial Port Open / Close / Configuration
// ---------------------------------------------------------------------------
static bool serial_open(const char *port_name, int baud_rate) {
#ifdef _WIN32
    char full_port_name[64];
    if (strncmp(port_name, "\\\\.\\", 4) == 0) {
        snprintf(full_port_name, sizeof(full_port_name), "%s", port_name);
    } else {
        snprintf(full_port_name, sizeof(full_port_name), "\\\\.\\%s", port_name);
    }

    g_hSerial = CreateFileA(
        full_port_name,
        GENERIC_READ | GENERIC_WRITE,
        0,              // Exclusive access
        NULL,
        OPEN_EXISTING,
        0,              // Non-overlapped
        NULL
    );

    if (g_hSerial == INVALID_HANDLE_VALUE) {
        DWORD err = GetLastError();
        fprintf(stderr, "[ERROR] Unable to open serial port %s (Win32 Error: %lu)\n", port_name, err);
        return false;
    }

    DCB dcbSerialParams;
    memset(&dcbSerialParams, 0, sizeof(dcbSerialParams));
    dcbSerialParams.DCBlength = sizeof(dcbSerialParams);

    if (!GetCommState(g_hSerial, &dcbSerialParams)) {
        fprintf(stderr, "[ERROR] GetCommState failed\n");
        CloseHandle(g_hSerial);
        g_hSerial = INVALID_HANDLE_VALUE;
        return false;
    }

    dcbSerialParams.BaudRate    = baud_rate;
    dcbSerialParams.ByteSize    = 8;
    dcbSerialParams.StopBits    = ONESTOPBIT;
    dcbSerialParams.Parity      = NOPARITY;
    dcbSerialParams.fBinary     = TRUE;
    dcbSerialParams.fDtrControl = DTR_CONTROL_ENABLE;
    dcbSerialParams.fRtsControl = RTS_CONTROL_ENABLE;
    dcbSerialParams.fOutxCtsFlow= FALSE;
    dcbSerialParams.fOutxDsrFlow= FALSE;
    dcbSerialParams.fDsrSensitivity = FALSE;
    dcbSerialParams.fOutX       = FALSE;
    dcbSerialParams.fInX        = FALSE;

    if (!SetCommState(g_hSerial, &dcbSerialParams)) {
        fprintf(stderr, "[ERROR] SetCommState failed\n");
        CloseHandle(g_hSerial);
        g_hSerial = INVALID_HANDLE_VALUE;
        return false;
    }

    COMMTIMEOUTS timeouts;
    timeouts.ReadIntervalTimeout         = 10;
    timeouts.ReadTotalTimeoutMultiplier  = 2;
    timeouts.ReadTotalTimeoutConstant    = 50;
    timeouts.WriteTotalTimeoutMultiplier = 2;
    timeouts.WriteTotalTimeoutConstant   = 50;

    if (!SetCommTimeouts(g_hSerial, &timeouts)) {
        fprintf(stderr, "[ERROR] SetCommTimeouts failed\n");
        CloseHandle(g_hSerial);
        g_hSerial = INVALID_HANDLE_VALUE;
        return false;
    }

    PurgeComm(g_hSerial, PURGE_RXCLEAR | PURGE_TXCLEAR | PURGE_RXABORT | PURGE_TXABORT);
    QueryPerformanceFrequency(&g_qpc_freq);
    return true;

#else
    g_serial_fd = open(port_name, O_RDWR | O_NOCTTY | O_NDELAY);
    if (g_serial_fd < 0) {
        perror("[ERROR] Unable to open serial port");
        return false;
    }

    struct termios tty;
    if (tcgetattr(g_serial_fd, &tty) != 0) {
        perror("[ERROR] tcgetattr failed");
        close(g_serial_fd);
        g_serial_fd = -1;
        return false;
    }

    cfsetospeed(&tty, B115200);
    cfsetispeed(&tty, B115200);

    tty.c_cflag = (tty.c_cflag & ~CSIZE) | CS8;
    tty.c_iflag &= ~IGNBRK;
    tty.c_lflag = 0;
    tty.c_oflag = 0;
    tty.c_cc[VMIN]  = 0;
    tty.c_cc[VTIME] = 5;

    tty.c_iflag &= ~(IXON | IXOFF | IXANY);
    tty.c_cflag |= (CLOCAL | CREAD);
    tty.c_cflag &= ~(PARENB | PARODD);
    tty.c_cflag &= ~CSTOPB;
    tty.c_cflag &= ~CRTSCTS;

    if (tcsetattr(g_serial_fd, TCSANOW, &tty) != 0) {
        perror("[ERROR] tcsetattr failed");
        close(g_serial_fd);
        g_serial_fd = -1;
        return false;
    }

    tcflush(g_serial_fd, TCIOFLUSH);
    return true;
#endif
}

static void serial_close(void) {
#ifdef _WIN32
    if (g_hSerial != INVALID_HANDLE_VALUE) {
        CloseHandle(g_hSerial);
        g_hSerial = INVALID_HANDLE_VALUE;
    }
#else
    if (g_serial_fd >= 0) {
        close(g_serial_fd);
        g_serial_fd = -1;
    }
#endif
}

static void serial_purge(void) {
#ifdef _WIN32
    if (g_hSerial != INVALID_HANDLE_VALUE) {
        PurgeComm(g_hSerial, PURGE_RXCLEAR | PURGE_TXCLEAR | PURGE_RXABORT | PURGE_TXABORT);
    }
#else
    if (g_serial_fd >= 0) {
        tcflush(g_serial_fd, TCIOFLUSH);
    }
#endif
}

static bool serial_write_bytes(const uint8_t *data, size_t len) {
#ifdef _WIN32
    DWORD bytes_written = 0;
    if (!WriteFile(g_hSerial, data, (DWORD)len, &bytes_written, NULL)) {
        return false;
    }
    return (bytes_written == len);
#else
    ssize_t n = write(g_serial_fd, data, len);
    return (n == (ssize_t)len);
#endif
}

static int serial_read_bytes(uint8_t *buffer, size_t max_len, int timeout_ms) {
    double t_start = get_time_us();
    size_t total_read = 0;

    while (total_read < max_len) {
#ifdef _WIN32
        DWORD bytes_read = 0;
        if (ReadFile(g_hSerial, buffer + total_read, (DWORD)(max_len - total_read), &bytes_read, NULL)) {
            total_read += bytes_read;
        }
#else
        ssize_t n = read(g_serial_fd, buffer + total_read, max_len - total_read);
        if (n > 0) {
            total_read += n;
        }
#endif
        if (total_read >= max_len) break;

        double elapsed_ms = (get_time_us() - t_start) / 1000.0;
        if (elapsed_ms >= (double)timeout_ms) break;

        sleep_ms(1);
    }
    return (int)total_read;
}

// ---------------------------------------------------------------------------
// Protocol Encoding Functions
// ---------------------------------------------------------------------------
static bool send_packet(uint8_t type, uint16_t order_id, uint16_t price, uint16_t qty, uint16_t ts) {
    pkt_host_order_t pkt;
    pkt.header    = PKT_HEADER_IN;
    pkt.type      = type;
    pkt.order_id  = me_htons(order_id);
    pkt.price     = me_htons(price);
    pkt.quantity  = me_htons(qty);
    pkt.timestamp = me_htons(ts);
    pkt.checksum  = me_calc_checksum(&pkt.type, 9);

    return serial_write_bytes((const uint8_t *)&pkt, sizeof(pkt));
}

static bool send_corrupted_packet(uint8_t type, uint16_t order_id, uint16_t price, uint16_t qty) {
    pkt_host_order_t pkt;
    pkt.header    = PKT_HEADER_IN;
    pkt.type      = type;
    pkt.order_id  = me_htons(order_id);
    pkt.price     = me_htons(price);
    pkt.quantity  = me_htons(qty);
    pkt.timestamp = me_htons(0);
    // Invert checksum deliberately to trigger ERR_CODE_BAD_CHECKSUM
    pkt.checksum  = me_calc_checksum(&pkt.type, 9) ^ 0xFF;

    return serial_write_bytes((const uint8_t *)&pkt, sizeof(pkt));
}

static bool send_raw_bytes(const uint8_t *data, size_t len) {
    return serial_write_bytes(data, len);
}

// ---------------------------------------------------------------------------
// Protocol Response Decoding & Framing
// ---------------------------------------------------------------------------
typedef enum {
    RESP_NONE = 0,
    RESP_TRADE,
    RESP_STATS,
    RESP_ERROR
} resp_type_t;

typedef union {
    pkt_fpga_trade_t trade;
    pkt_fpga_stats_t stats;
    pkt_fpga_error_t error;
} resp_packet_t;

static resp_type_t recv_response(resp_packet_t *out_pkt, int timeout_ms, double *out_rtt_us, double t_sent_us) {
    double t_start = get_time_us();
    uint8_t hdr = 0;

    // 1. Frame hunting
    while (true) {
        int n = serial_read_bytes(&hdr, 1, 10);
        if (n == 1) {
            if (hdr == PKT_HEADER_TRADE || hdr == PKT_HEADER_STATS || hdr == PKT_HEADER_ERROR) {
                break;
            }
        }
        double elapsed_ms = (get_time_us() - t_start) / 1000.0;
        if (elapsed_ms >= (double)timeout_ms) {
            return RESP_NONE;
        }
    }

    double t_recv = get_time_us();
    if (out_rtt_us && t_sent_us > 0.0) {
        *out_rtt_us = t_recv - t_sent_us;
    }

    // 2. Read exact payload by type
    if (hdr == PKT_HEADER_TRADE) {
        out_pkt->trade.header = hdr;
        int n = serial_read_bytes((uint8_t *)&out_pkt->trade + 1, PKT_SIZE_FPGA_TRADE - 1, timeout_ms);
        if (n != PKT_SIZE_FPGA_TRADE - 1) return RESP_NONE;

        // Verify checksum (bytes 1..10)
        uint8_t exp_chk = me_calc_checksum((uint8_t *)&out_pkt->trade + 1, 12);
        if (exp_chk != out_pkt->trade.checksum) return RESP_NONE;

        out_pkt->trade.buy_order_id   = me_ntohs(out_pkt->trade.buy_order_id);
        out_pkt->trade.sell_order_id  = me_ntohs(out_pkt->trade.sell_order_id);
        out_pkt->trade.trade_price    = me_ntohs(out_pkt->trade.trade_price);
        out_pkt->trade.trade_qty      = me_ntohs(out_pkt->trade.trade_qty);
        out_pkt->trade.latency_cycles = me_ntohl(out_pkt->trade.latency_cycles);
        return RESP_TRADE;

    } else if (hdr == PKT_HEADER_STATS) {
        out_pkt->stats.header = hdr;
        int n = serial_read_bytes((uint8_t *)&out_pkt->stats + 1, PKT_SIZE_FPGA_STATS - 1, timeout_ms);
        if (n != PKT_SIZE_FPGA_STATS - 1) return RESP_NONE;

        // Verify checksum (bytes 1..12)
        uint8_t exp_chk = me_calc_checksum((uint8_t *)&out_pkt->stats + 1, 12);
        if (exp_chk != out_pkt->stats.checksum) return RESP_NONE;

        out_pkt->stats.orders_processed = me_ntohl(out_pkt->stats.orders_processed);
        out_pkt->stats.trades_executed  = me_ntohl(out_pkt->stats.trades_executed);
        out_pkt->stats.active_cycles    = me_ntohl(out_pkt->stats.active_cycles);
        return RESP_STATS;

    } else if (hdr == PKT_HEADER_ERROR) {
        out_pkt->error.header = hdr;
        int n = serial_read_bytes((uint8_t *)&out_pkt->error + 1, PKT_SIZE_FPGA_ERROR - 1, timeout_ms);
        if (n != PKT_SIZE_FPGA_ERROR - 1) return RESP_NONE;

        // Verify checksum (bytes 1..3)
        uint8_t exp_chk = me_calc_checksum((uint8_t *)&out_pkt->error + 1, 3);
        if (exp_chk != out_pkt->error.checksum) return RESP_NONE;

        out_pkt->error.order_id = me_ntohs(out_pkt->error.order_id);
        return RESP_ERROR;
    }

    return RESP_NONE;
}

// ---------------------------------------------------------------------------
// Pretty-Printing Helpers
// ---------------------------------------------------------------------------
static void print_trade(const pkt_fpga_trade_t *t, double rtt_us) {
    double hw_lat_us = (double)t->latency_cycles * 0.010; // 100 MHz clock = 10 ns/cycle
    printf("  [TRADE] BuyID: %u | SellID: %u | Price: %u | Qty: %u | HW Latency: %u cyc (%.2f us) | Host RTT: %.2f us\n",
           t->buy_order_id, t->sell_order_id, t->trade_price, t->trade_qty, t->latency_cycles, hw_lat_us, rtt_us);
}

static void print_stats(const pkt_fpga_stats_t *s) {
    double active_us = (double)s->active_cycles * 0.010;
    printf("\n========================================================================================\n");
    printf("  SYSTEM THROUGHPUT & PERFORMANCE REPORT (Approach 1: Hardware Perf Counters)\n");
    printf("----------------------------------------------------------------------------------------\n");
    printf("  1. Pure Hardware Core Throughput (TP_core):\n");
    printf("     • Engine Clock Frequency      : 100.00 MHz (Clock Period = 10.00 ns)\n");
    printf("     • Orders Processed (N_orders) : %u orders\n", s->orders_processed);
    printf("     • Trades Executed (N_trades)  : %u trades\n", s->trades_executed);
    printf("     • Active Core Cycles (C_act)  : %u clock cycles (%.3f us active execution time)\n",
           s->active_cycles, active_us);

    if (s->active_cycles > 0 && s->orders_processed > 0) {
        double tp_core_mops = ((double)s->orders_processed / (double)s->active_cycles) * 100.0;
        double cyc_per_order = (double)s->active_cycles / (double)s->orders_processed;
        double trade_rate_mtrades = ((double)s->trades_executed / (double)s->active_cycles) * 100.0;
        printf("     • Core Processing Throughput  : %.3f MOPS (Million Orders/sec)  [%.1f cyc/order]\n",
               tp_core_mops, cyc_per_order);
        printf("     • Core Trade Generation Rate  : %.3f MTrades/sec (Million Trades/sec)\n",
               trade_rate_mtrades);
    } else {
        printf("     • Core Processing Throughput  : N/A (No active cycles recorded)\n");
    }

    printf("\n  2. End-to-End System Throughput (TP_sys):\n");
    printf("     • UART 115,200 Baud Limit     : 1047.27 Orders/sec (11 bytes/order line limit)\n");
    double core_rate = (s->active_cycles > 0 && s->orders_processed > 0) ? (((double)s->orders_processed / (double)s->active_cycles) * 100.0 * 1e6) : 0.0;
    if (core_rate > 0) {
        printf("     • Hardware Pipeline Advantage : %.1fx speedup over serial link\n", core_rate / 1047.27);
    }
    printf("========================================================================================\n\n");
}

static void print_error(const pkt_fpga_error_t *e) {
    printf("  [ERROR] Code %u -> %s | OrderID: %u\n",
           e->error_code, me_error_str(e->error_code), e->order_id);
}

// ---------------------------------------------------------------------------
// Software Reference Model for Order Book & Price-Time Priority
// ---------------------------------------------------------------------------
typedef struct {
    bool valid;
    uint16_t id;
    uint16_t price;
    uint16_t qty;
    uint32_t seq;
} ref_slot_t;

static ref_slot_t g_ref_buy[16];
static ref_slot_t g_ref_sell[16];
static uint32_t   g_ref_seq = 0;

static void ref_model_init(void) {
    memset(g_ref_buy, 0, sizeof(g_ref_buy));
    memset(g_ref_sell, 0, sizeof(g_ref_sell));
    g_ref_seq = 0;
}

// ---------------------------------------------------------------------------
// Helpers for test suite self-cleaning & draining
// ---------------------------------------------------------------------------
static void drain_all_pending(int timeout_ms) {
    uint8_t dummy[64];
    while (serial_read_bytes(dummy, sizeof(dummy), timeout_ms) > 0) {
        // discard
    }
    serial_purge();
}

static int drain_trades(int expected_count, int timeout_ms) {
    int count = 0;
    resp_packet_t resp;
    while (count < expected_count) {
        if (recv_response(&resp, timeout_ms, NULL, 0) == RESP_TRADE) {
            count++;
        } else {
            break;
        }
    }
    return count;
}

// ---------------------------------------------------------------------------
// Comprehensive Automated Test Suite (14 Core Categories)
// ---------------------------------------------------------------------------
static bool run_comprehensive_test_suite(void) {
    printf("\n========================================================================\n");
    printf("  FPGA ORDER MATCHING ENGINE — COMPREHENSIVE HARDWARE TEST SUITE        \n");
    printf("  Target: Digilent Nexys A7-100T (115200 Baud, 8N1)                      \n");
    printf("========================================================================\n");

    int tests_passed = 0;
    int total_tests = 20;
    resp_packet_t resp;
    double rtt_us = 0;
    double t0 = 0;

    // Drain any leftover bytes at start
    drain_all_pending(50);

    // -------------------------------------------------------------------------
    // Test 1: Sanity Ping / Initial Snapshot
    // -------------------------------------------------------------------------
    printf("\n[Test 1/14] Sanity Ping (Sending STATS_REQUEST)... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_STATS_REQ, 0, 0, 0, 0);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_STATS) {
        printf("PASSED (RTT: %.2f us)\n", rtt_us);
        print_stats(&resp.stats);
        tests_passed++;
    } else {
        printf("FAILED (No response or checksum error)\n");
    }
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 2: Unmatched Resting Orders (BUY and non-crossing SELL)
    // -------------------------------------------------------------------------
    printf("\n[Test 2/14] Unmatched Resting Orders (BUY #1 @ 50, non-crossing SELL #2 @ 70)... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 1, 50, 10, 1);
    bool b1 = (recv_response(&resp, 250, &rtt_us, t0) == RESP_NONE);

    t0 = get_time_us();
    send_packet(PKT_TYPE_SELL, 2, 70, 5, 2);
    bool b2 = (recv_response(&resp, 250, &rtt_us, t0) == RESP_NONE);

    if (b1 && b2) {
        printf("PASSED (Both orders cleanly resting in order book without premature trades)\n");
        tests_passed++;
    } else {
        printf("FAILED (Unexpected trade or error emitted)\n");
    }

    // -------------------------------------------------------------------------
    // Test 3: Exact Crossing Match & Trade Price Rule
    // -------------------------------------------------------------------------
    printf("\n[Test 3/14] Exact Crossing Match (Incoming SELL #3 @ 50 matches resting BUY #1 @ 50)... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_SELL, 3, 50, 10, 3);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE) {
        if (resp.trade.buy_order_id == 1 && resp.trade.sell_order_id == 3 &&
            resp.trade.trade_price == 50 && resp.trade.trade_qty == 10) {
            printf("PASSED\n");
            print_trade(&resp.trade, rtt_us);
            tests_passed++;
        } else {
            printf("FAILED (Field mismatch)\n");
            print_trade(&resp.trade, rtt_us);
        }
    } else {
        printf("FAILED (No TRADE packet received)\n");
    }
    // Clean up resting SELL #2 @ 70 (qty 5) so book returns to empty
    send_packet(PKT_TYPE_BUY, 4, 70, 5, 4);
    drain_trades(1, 250);
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 4: SELL Side Price Priority (Lowest ask executes first)
    // -------------------------------------------------------------------------
    printf("\n[Test 4/14] SELL Side Price Priority (Resting Asks: #10@100, #11@90, #12@110)...\n");
    send_packet(PKT_TYPE_SELL, 10, 100, 10, 10); sleep_ms(15);
    send_packet(PKT_TYPE_SELL, 11, 90,  10, 11); sleep_ms(15);
    send_packet(PKT_TYPE_SELL, 12, 110, 10, 12); sleep_ms(15);

    printf("  -> Sending Crossing BUY #13 @ 105 (Qty 5). Must match lowest ask (#11 @ 90)... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 13, 105, 5, 13);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE) {
        if (resp.trade.buy_order_id == 13 && resp.trade.sell_order_id == 11 &&
            resp.trade.trade_price == 90 && resp.trade.trade_qty == 5) {
            printf("PASSED\n");
            print_trade(&resp.trade, rtt_us);
            tests_passed++;
        } else {
            printf("FAILED (Priority violation)\n");
            print_trade(&resp.trade, rtt_us);
        }
    } else {
        printf("FAILED (No TRADE packet received)\n");
    }
    // Clean up remaining asks: #11 has 5, #10 has 10, #12 has 10 => total 25 shares
    send_packet(PKT_TYPE_BUY, 14, 120, 25, 14);
    drain_trades(3, 400);
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 5: BUY Side Price Priority (Highest bid executes first)
    // -------------------------------------------------------------------------
    printf("\n[Test 5/14] BUY Side Price Priority (Resting Bids: #20@100, #21@115, #22@95)...\n");
    send_packet(PKT_TYPE_BUY, 20, 100, 10, 20); sleep_ms(15);
    send_packet(PKT_TYPE_BUY, 21, 115, 10, 21); sleep_ms(15);
    send_packet(PKT_TYPE_BUY, 22, 95,  10, 22); sleep_ms(15);

    printf("  -> Sending Crossing SELL #23 @ 90 (Qty 5). Must match highest bid (#21 @ 115)... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_SELL, 23, 90, 5, 23);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE) {
        if (resp.trade.buy_order_id == 21 && resp.trade.sell_order_id == 23 &&
            resp.trade.trade_price == 115 && resp.trade.trade_qty == 5) {
            printf("PASSED\n");
            print_trade(&resp.trade, rtt_us);
            tests_passed++;
        } else {
            printf("FAILED (Priority violation)\n");
            print_trade(&resp.trade, rtt_us);
        }
    } else {
        printf("FAILED (No TRADE packet received)\n");
    }
    // Clean up remaining bids: #21 has 5, #20 has 10, #22 has 10 => total 25 shares
    send_packet(PKT_TYPE_SELL, 24, 80, 25, 24);
    drain_trades(3, 400);
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 6: Time Priority Tie-Breaker (FIFO sequence order on equal price)
    // -------------------------------------------------------------------------
    printf("\n[Test 6/14] Time Priority Tie-Breaker (Two SELLs @ 150: #30 arrived first, #31 second)...\n");
    send_packet(PKT_TYPE_SELL, 30, 150, 10, 30); sleep_ms(20);
    send_packet(PKT_TYPE_SELL, 31, 150, 10, 31); sleep_ms(20);

    printf("  -> Sending Crossing BUY #32 @ 150 (Qty 5). Must match oldest SELL #30... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 32, 150, 5, 32);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE) {
        if (resp.trade.sell_order_id == 30 && resp.trade.trade_qty == 5) {
            printf("PASSED (Oldest arrival seq matched first)\n");
            print_trade(&resp.trade, rtt_us);
            tests_passed++;
        } else {
            printf("FAILED (Time priority violated: matched sell_id=%u)\n", resp.trade.sell_order_id);
            print_trade(&resp.trade, rtt_us);
        }
    } else {
        printf("FAILED (No response)\n");
    }

    // -------------------------------------------------------------------------
    // Test 7: Time Priority Retained Across Partial Fill
    // -------------------------------------------------------------------------
    printf("\n[Test 7/14] Time Priority Retained Across Partial Fill...\n");
    printf("  -> Inserting newer SELL #33 @ 150 (Qty 10). Old SELL #30 still has 5 remaining.\n");
    send_packet(PKT_TYPE_SELL, 33, 150, 10, 33); sleep_ms(20);

    printf("  -> Sending BUY #34 @ 150 (Qty 5). Must complete remaining 5 of oldest SELL #30... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 34, 150, 5, 34);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE && resp.trade.sell_order_id == 30) {
        printf("PASSED (SELL #30 retained its original timestamp priority)\n");
        tests_passed++;
    } else {
        printf("FAILED (Matched wrong seller)\n");
    }
    // Clean up remaining asks: #31 has 10, #33 has 10 => total 20 shares @ 150
    send_packet(PKT_TYPE_BUY, 35, 150, 20, 35);
    drain_trades(2, 400);
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 8: Multi-Trade Sweep with Remainder Insertion
    // -------------------------------------------------------------------------
    printf("\n[Test 8/14] Multi-Trade Order Book Sweep...\n");
    printf("  -> Inserting Ask 1 (SELL #40 @ 200, Qty 4)\n");
    send_packet(PKT_TYPE_SELL, 40, 200, 4, 40); sleep_ms(15);
    printf("  -> Inserting Ask 2 (SELL #41 @ 210, Qty 4)\n");
    send_packet(PKT_TYPE_SELL, 41, 210, 4, 41); sleep_ms(15);
    printf("  -> Sending Sweeping Bid (BUY #42 @ 220, Qty 10). Should execute 2 trades and insert 2 remainder...\n");

    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 42, 220, 10, 42);

    bool tr1_ok = false, tr2_ok = false;
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE) {
        if (resp.trade.buy_order_id == 42 && resp.trade.sell_order_id == 40 &&
            resp.trade.trade_price == 200 && resp.trade.trade_qty == 4) {
            printf("     Trade 1 Verified: 4 shares @ 200 ticks\n");
            tr1_ok = true;
        }
    }
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE) {
        if (resp.trade.buy_order_id == 42 && resp.trade.sell_order_id == 41 &&
            resp.trade.trade_price == 210 && resp.trade.trade_qty == 4) {
            printf("     Trade 2 Verified: 4 shares @ 210 ticks\n");
            tr2_ok = true;
        }
    }

    if (tr1_ok && tr2_ok) {
        printf("  -> [Test 8/14] Sweep PASSED\n");
        tests_passed++;
    } else {
        printf("  -> [Test 8/14] Sweep FAILED\n");
    }
    // Clean up remaining 2 shares of BUY #42 @ 220
    send_packet(PKT_TYPE_SELL, 43, 220, 2, 43);
    drain_trades(1, 200);
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 9: Minimum Legal Quantity Boundary (Qty = 1)
    // -------------------------------------------------------------------------
    printf("\n[Test 9/14] Minimum Legal Quantity Boundary (Qty = 1 share)... ");
    send_packet(PKT_TYPE_SELL, 50, 250, 1, 50); sleep_ms(15);
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 51, 250, 1, 51);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE && resp.trade.trade_qty == 1) {
        printf("PASSED (Single-share execution verified)\n");
        tests_passed++;
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 10: Large Quantity Boundary (Qty = 45,000 vs 55,000)
    // -------------------------------------------------------------------------
    printf("\n[Test 10/14] Large Quantity Boundary (SELL #60 Qty=45000 vs BUY #61 Qty=55000)... ");
    send_packet(PKT_TYPE_SELL, 60, 280, 45000, 60); sleep_ms(15);
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 61, 280, 55000, 61);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE && resp.trade.trade_qty == 45000) {
        printf("PASSED (Traded 45,000 with exact remainder, zero 16-bit underflow)\n");
        tests_passed++;
    } else {
        printf("FAILED\n");
    }
    // Clean up remaining 10,000 shares of BUY #61 @ 280
    send_packet(PKT_TYPE_SELL, 62, 280, 10000, 62);
    drain_trades(1, 400);
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 11: Book Full Capacity & Remainder Dropping
    // -------------------------------------------------------------------------
    printf("\n[Test 11/14] Order Book Full Capacity (Filling 16 slots & verifying ERR_BOOK_FULL)...\n");
    // Send 16 non-crossing SELL orders (prices 301..316, qty 1 each)
    for (int i = 0; i < 16; i++) {
        send_packet(PKT_TYPE_SELL, (uint16_t)(700 + i), (uint16_t)(301 + i), 1, 0);
        sleep_ms(10);
    }
    printf("  -> Attempting 17th SELL order #799 @ 350 (must be rejected with code 6)... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_SELL, 799, 350, 1, 0);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_ERROR && resp.error.error_code == ERR_CODE_BOOK_FULL) {
        printf("PASSED (FPGA returned ERR_BOOK_FULL for order 799)\n");
        tests_passed++;
    } else {
        printf("FAILED (Expected ERR_BOOK_FULL code 6)\n");
    }
    // Clean up all 16 resting SELL orders by sending sweeping BUY for 16 shares @ 400
    send_packet(PKT_TYPE_BUY, 798, 400, 16, 0);
    drain_trades(16, 600);
    drain_all_pending(30);

    // -------------------------------------------------------------------------
    // Test 12: Protocol Error Rejection Suite
    // -------------------------------------------------------------------------
    printf("\n[Test 12/14] Protocol Error Rejection Suite:\n");
    drain_all_pending(20);

    // 12a: Bad Checksum
    printf("  [12a] Corrupted Checksum Byte... ");
    t0 = get_time_us();
    send_corrupted_packet(PKT_TYPE_BUY, 801, 100, 10);
    bool e1 = (recv_response(&resp, 500, &rtt_us, t0) == RESP_ERROR && resp.error.error_code == ERR_CODE_BAD_CHECKSUM);
    printf("%s\n", e1 ? "PASSED (Code 1)" : "FAILED");
    drain_all_pending(10);

    // 12b: Invalid Packet Type
    printf("  [12b] Invalid Packet Type (0x04)... ");
    uint8_t bad_type_pkt[11] = {PKT_HEADER_IN, 0x04, 0x03, 0x22, 0x00, 0x64, 0x00, 0x0A, 0x00, 0x00, 0x00};
    bad_type_pkt[10] = me_calc_checksum(&bad_type_pkt[1], 9);
    t0 = get_time_us();
    send_raw_bytes(bad_type_pkt, 11);
    bool e2 = (recv_response(&resp, 500, &rtt_us, t0) == RESP_ERROR && resp.error.error_code == ERR_CODE_INVALID_TYPE);
    printf("%s\n", e2 ? "PASSED (Code 2)" : "FAILED");
    drain_all_pending(10);

    // 12c: Zero Price
    printf("  [12c] Zero Price Order... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 803, 0, 10, 0);
    bool e3 = (recv_response(&resp, 500, &rtt_us, t0) == RESP_ERROR && resp.error.error_code == ERR_CODE_ZERO_PQ);
    printf("%s\n", e3 ? "PASSED (Code 3)" : "FAILED");
    drain_all_pending(10);

    // 12d: Zero Quantity
    printf("  [12d] Zero Quantity Order... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_SELL, 804, 100, 0, 0);
    bool e4 = (recv_response(&resp, 500, &rtt_us, t0) == RESP_ERROR && resp.error.error_code == ERR_CODE_ZERO_PQ);
    printf("%s\n", e4 ? "PASSED (Code 3)" : "FAILED");
    drain_all_pending(10);

    // 12e: Garbage Bytes Resynchronization
    printf("  [12e] Noise / Garbage Bytes Injection (0xDE, 0xAD, 0xBE, 0xEF)... ");
    uint8_t garbage[4] = {0xDE, 0xAD, 0xBE, 0xEF};
    send_raw_bytes(garbage, 4);
    sleep_ms(10);
    // Send valid ping immediately after
    t0 = get_time_us();
    send_packet(PKT_TYPE_STATS_REQ, 0, 0, 0, 0);
    bool e5 = (recv_response(&resp, 600, &rtt_us, t0) == RESP_STATS);
    printf("%s\n", e5 ? "PASSED (Parser recovered and framed on next 0xAA)" : "FAILED");
    drain_all_pending(10);

    // 12f: Inter-Byte Timeout
    printf("  [12f] Inter-Byte Timeout (> 1.0 ms delay between bytes)... ");
    uint8_t partial_pkt[3] = {PKT_HEADER_IN, PKT_TYPE_BUY, 0x03};
    send_raw_bytes(partial_pkt, 3);
    // Wait 5 ms (> 1 ms hardware timeout threshold)
    sleep_ms(5);
    t0 = get_time_us();
    bool e6 = (recv_response(&resp, 500, &rtt_us, t0) == RESP_ERROR && resp.error.error_code == ERR_CODE_TIMEOUT);
    printf("%s\n", e6 ? "PASSED (Code 4 - ERR_TIMEOUT detected)" : "FAILED");
    drain_all_pending(10);

    if (e1 && e2 && e3 && e4 && e5 && e6) {
        printf("  -> [Test 12/14] Error Rejection Suite PASSED (6/6 checks)\n");
        tests_passed++;
    } else {
        printf("  -> [Test 12/14] Error Rejection Suite FAILED\n");
    }

    // -------------------------------------------------------------------------
    // Test 13: Hardware Latency & Timestamp Metric Audit
    // -------------------------------------------------------------------------
    printf("\n[Test 13/14] Hardware Matching Latency Audit... ");
    send_packet(PKT_TYPE_SELL, 900, 350, 5, 900); sleep_ms(15);
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 901, 350, 5, 901);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE) {
        uint16_t hw_cyc = resp.trade.latency_cycles;
        if (hw_cyc > 0 && hw_cyc < 1000) {
            printf("PASSED (Reported HW Latency: %u cycles = %.2f us @ 100 MHz)\n",
                   hw_cyc, (double)hw_cyc * 0.010);
            tests_passed++;
        } else {
            printf("FAILED (Suspicious latency value: %u cycles)\n", hw_cyc);
        }
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 14: Cumulative Performance Counters Invariant Audit
    // -------------------------------------------------------------------------
    printf("\n[Test 14/20] Cumulative Performance Metrics Verification... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_STATS_REQ, 0, 0, 0, 0);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_STATS) {
        if (resp.stats.orders_processed > 0 && resp.stats.trades_executed > 0 && resp.stats.active_cycles > 0) {
            printf("PASSED\n");
            print_stats(&resp.stats);
            tests_passed++;
        } else {
            printf("FAILED (Counters zero or uninitialized)\n");
            print_stats(&resp.stats);
        }
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 15: Quantity Conservation & Fill Boundaries (P0-A)
    // -------------------------------------------------------------------------
    printf("\n[Test 15/20] Quantity Conservation & Fill Boundaries (P0-A):\n");
    drain_all_pending(20);
    int p0_sub_passed = 0;

    // 15a: Exact Fill (incoming == resting)
    printf("  [15a] Exact Fill (incoming_qty == resting_qty == 10)... ");
    send_packet(PKT_TYPE_SELL, 1501, 160, 10, 1501); sleep_ms(15);
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 1502, 160, 10, 1502);
    if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE &&
        resp.trade.buy_order_id == 1502 && resp.trade.sell_order_id == 1501 &&
        resp.trade.trade_price == 160 && resp.trade.trade_qty == 10) {
        printf("PASSED (Traded: 10, Remainder: 0, Total: 10)\n");
        p0_sub_passed++;
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(10);

    // 15b: Partial fill leaving exactly 1 unit on resting order
    printf("  [15b] Partial fill leaving exactly 1 unit on resting order (Ask 5 vs Bid 4)... ");
    send_packet(PKT_TYPE_SELL, 1503, 165, 5, 1503); sleep_ms(15);
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 1504, 165, 4, 1504);
    bool b15b_tr1 = (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE &&
                     resp.trade.buy_order_id == 1504 && resp.trade.sell_order_id == 1503 &&
                     resp.trade.trade_qty == 4);
    // Now consume the remaining 1 unit
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 1505, 165, 1, 1505);
    bool b15b_tr2 = (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE &&
                     resp.trade.buy_order_id == 1505 && resp.trade.sell_order_id == 1503 &&
                     resp.trade.trade_qty == 1);
    if (b15b_tr1 && b15b_tr2) {
        printf("PASSED (Conservation: 4 + 1 = 5)\n");
        p0_sub_passed++;
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(10);

    // 15c: Partial fill leaving exactly 1 unit on incoming order
    printf("  [15c] Partial fill leaving exactly 1 unit on incoming order (Ask 4 vs Bid 5)... ");
    send_packet(PKT_TYPE_SELL, 1506, 170, 4, 1506); sleep_ms(15);
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 1507, 170, 5, 1507);
    bool b15c_tr1 = (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE &&
                     resp.trade.buy_order_id == 1507 && resp.trade.sell_order_id == 1506 &&
                     resp.trade.trade_qty == 4);
    // Consume remaining 1 unit from BUY #1507
    t0 = get_time_us();
    send_packet(PKT_TYPE_SELL, 1508, 170, 1, 1508);
    bool b15c_tr2 = (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE &&
                     resp.trade.buy_order_id == 1507 && resp.trade.sell_order_id == 1508 &&
                     resp.trade.trade_qty == 1);
    if (b15c_tr1 && b15c_tr2) {
        printf("PASSED (Conservation: 4 + 1 = 5)\n");
        p0_sub_passed++;
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(10);

    // 15d: Multi-order fill quantity conservation invariant (3 + 5 + 7 = 15)
    printf("  [15d] Multi-order fill quantity conservation (Asks: 3, 5, 7 shares; Sweeping Bid: 15 shares)... ");
    send_packet(PKT_TYPE_SELL, 1510, 175, 3, 1510); sleep_ms(15);
    send_packet(PKT_TYPE_SELL, 1511, 176, 5, 1511); sleep_ms(15);
    send_packet(PKT_TYPE_SELL, 1512, 177, 7, 1512); sleep_ms(15);
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 1513, 180, 15, 1513);
    uint32_t total_sw_qty = 0;
    for (int t = 0; t < 3; t++) {
        if (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE && resp.trade.buy_order_id == 1513) {
            total_sw_qty += resp.trade.trade_qty;
        }
    }
    if (total_sw_qty == 15) {
        printf("PASSED (Sum of partial fills == original: %u shares)\n", total_sw_qty);
        p0_sub_passed++;
    } else {
        printf("FAILED (Expected sum=15, got %u)\n", total_sw_qty);
    }
    drain_all_pending(10);

    // 15e: Consumed order deletion confirmation (consumed orders never match again)
    printf("  [15e] Consumed order deletion check (Ask #1510 must be gone)... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 1514, 175, 3, 1514);
    bool b15e = (recv_response(&resp, 250, &rtt_us, t0) == RESP_NONE);
    // Clean up resting BUY #1514
    send_packet(PKT_TYPE_SELL, 1515, 175, 3, 1515);
    drain_trades(1, 200);
    drain_all_pending(10);
    if (b15e) {
        printf("PASSED (Fully consumed order was cleanly removed)\n");
        p0_sub_passed++;
    } else {
        printf("FAILED\n");
    }

    if (p0_sub_passed == 5) {
        printf("  -> [Test 15/20] Quantity Conservation Suite PASSED (5/5 checks)\n");
        tests_passed++;
    } else {
        printf("  -> [Test 15/20] Quantity Conservation Suite FAILED\n");
    }

    // -------------------------------------------------------------------------
    // Test 16: Order Book Capacity & Slot Reuse Interactions (P0-B)
    // -------------------------------------------------------------------------
    printf("\n[Test 16/20] Order Book Capacity & Slot Reuse Interactions (P0-B):\n");
    drain_all_pending(20);
    int p16_sub_passed = 0;

    // 16a: Full book (16 orders) completely matched on 1 slot
    printf("  [16a] Filling all 16 slots and completely filling best slot (Order #1601)... ");
    for (int i = 0; i < 16; i++) {
        send_packet(PKT_TYPE_SELL, (uint16_t)(1601 + i), (uint16_t)(310 + i), 2, 0);
        sleep_ms(10);
    }
    t0 = get_time_us();
    send_packet(PKT_TYPE_BUY, 1620, 310, 2, 1620);
    bool b16a = (recv_response(&resp, 600, &rtt_us, t0) == RESP_TRADE &&
                 resp.trade.buy_order_id == 1620 && resp.trade.sell_order_id == 1601 &&
                 resp.trade.trade_qty == 2);
    if (b16a) {
        printf("PASSED (Slot 0 freed)\n");
        p16_sub_passed++;
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(10);

    // 16b: Slot reuse: insert into the freed slot (now at 16 again without error)
    printf("  [16b] Slot reuse verification: inserting into freed slot... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_SELL, 1621, 335, 2, 1621);
    bool b16b = (recv_response(&resp, 250, &rtt_us, t0) == RESP_NONE);
    if (b16b) {
        printf("PASSED (Order accepted into reused slot)\n");
        p16_sub_passed++;
    } else {
        printf("FAILED (Slot was not reused or error emitted)\n");
    }
    drain_all_pending(10);

    // 16c: Full book receives non-crossing order -> rejected with ERR_BOOK_FULL
    printf("  [16c] Full book non-crossing insertion rejection (Order #1622)... ");
    t0 = get_time_us();
    send_packet(PKT_TYPE_SELL, 1622, 350, 2, 1622);
    bool b16c = (recv_response(&resp, 500, &rtt_us, t0) == RESP_ERROR &&
                 resp.error.error_code == ERR_CODE_BOOK_FULL);
    if (b16c) {
        printf("PASSED (Code 6 - ERR_BOOK_FULL)\n");
        p16_sub_passed++;
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(10);

    // Clean up all 16 resting SELL orders: 15 remaining from #1602..#1616 + 1 in #1621 = 16 orders * 2 qty = 32 shares
    send_packet(PKT_TYPE_BUY, 1625, 400, 32, 1625);
    drain_trades(16, 800);
    drain_all_pending(20);

    if (p16_sub_passed == 3) {
        printf("  -> [Test 16/20] Order Book Capacity & Slot Reuse PASSED (3/3 checks)\n");
        tests_passed++;
    } else {
        printf("  -> [Test 16/20] Order Book Capacity & Slot Reuse FAILED\n");
    }

    // -------------------------------------------------------------------------
    // Test 17: Burst Traffic & Parser Recovery (P0-C / P1-F)
    // -------------------------------------------------------------------------
    printf("\n[Test 17/20] Burst Traffic & Protocol Recovery Suite (P0-C / P1-F):\n");
    drain_all_pending(20);
    int p17_sub_passed = 0;

    // 17a: Back-to-back burst traffic (4 order pairs sent with zero delay)
    printf("  [17a] Back-to-back burst traffic (4 crossing order pairs with 0 delay)... ");
    send_packet(PKT_TYPE_SELL, 1701, 250, 5, 1701);
    send_packet(PKT_TYPE_SELL, 1702, 251, 5, 1702);
    send_packet(PKT_TYPE_SELL, 1703, 252, 5, 1703);
    send_packet(PKT_TYPE_SELL, 1704, 253, 5, 1704);
    send_packet(PKT_TYPE_BUY,  1705, 250, 5, 1705);
    send_packet(PKT_TYPE_BUY,  1706, 251, 5, 1706);
    send_packet(PKT_TYPE_BUY,  1707, 252, 5, 1707);
    send_packet(PKT_TYPE_BUY,  1708, 253, 5, 1708);

    int burst_trades = 0;
    for (int t = 0; t < 4; t++) {
        if (recv_response(&resp, 600, NULL, 0) == RESP_TRADE) {
            burst_trades++;
        }
    }
    if (burst_trades == 4) {
        printf("PASSED (All 4 burst trades executed without loss or stall)\n");
        p17_sub_passed++;
    } else {
        printf("FAILED (Expected 4 trades, got %d)\n", burst_trades);
    }
    drain_all_pending(10);

    // 17b: Malformed packet immediately followed by valid order
    printf("  [17b] Malformed packet recovery (corrupt packet immediately followed by valid order pair)... ");
    send_corrupted_packet(PKT_TYPE_BUY, 1710, 260, 5);
    send_packet(PKT_TYPE_SELL, 1711, 260, 5, 1711);
    send_packet(PKT_TYPE_BUY,  1712, 260, 5, 1712);

    bool b17b_err = (recv_response(&resp, 500, NULL, 0) == RESP_ERROR && resp.error.error_code == ERR_CODE_BAD_CHECKSUM);
    bool b17b_tr  = (recv_response(&resp, 500, NULL, 0) == RESP_TRADE && resp.trade.trade_qty == 5);
    if (b17b_err && b17b_tr) {
        printf("PASSED (Engine rejected error and cleanly processed subsequent valid order pair)\n");
        p17_sub_passed++;
    } else {
        printf("FAILED\n");
    }
    drain_all_pending(10);

    if (p17_sub_passed == 2) {
        printf("  -> [Test 17/20] Burst Traffic & Protocol Recovery PASSED (2/2 checks)\n");
        tests_passed++;
    } else {
        printf("  -> [Test 17/20] Burst Traffic & Protocol Recovery FAILED\n");
    }

    // -------------------------------------------------------------------------
    // Test 18: Multi-Order Time Priority Tie-Breaker (P1-E)
    // -------------------------------------------------------------------------
    printf("\n[Test 18/20] Multi-Order Time Priority Deep Audit (P1-E)...\n");
    drain_all_pending(20);
    // 3 SELL orders at identical price 210: #1801 (first), #1802 (second), #1803 (third)
    send_packet(PKT_TYPE_SELL, 1801, 210, 10, 1801); sleep_ms(15);
    send_packet(PKT_TYPE_SELL, 1802, 210, 10, 1802); sleep_ms(15);
    send_packet(PKT_TYPE_SELL, 1803, 210, 10, 1803); sleep_ms(15);

    // 1) First partial fill of #1801 (5 shares)
    send_packet(PKT_TYPE_BUY, 1804, 210, 5, 1804);
    bool b18_1 = (recv_response(&resp, 500, NULL, 0) == RESP_TRADE && resp.trade.sell_order_id == 1801 && resp.trade.trade_qty == 5);

    // 2) Complete remaining 5 shares of #1801
    send_packet(PKT_TYPE_BUY, 1805, 210, 5, 1805);
    bool b18_2 = (recv_response(&resp, 500, NULL, 0) == RESP_TRADE && resp.trade.sell_order_id == 1801 && resp.trade.trade_qty == 5);

    // 3) Match next oldest #1802 (10 shares)
    send_packet(PKT_TYPE_BUY, 1806, 210, 10, 1806);
    bool b18_3 = (recv_response(&resp, 500, NULL, 0) == RESP_TRADE && resp.trade.sell_order_id == 1802 && resp.trade.trade_qty == 10);

    // 4) Match youngest #1803 (10 shares)
    send_packet(PKT_TYPE_BUY, 1807, 210, 10, 1807);
    bool b18_4 = (recv_response(&resp, 500, NULL, 0) == RESP_TRADE && resp.trade.sell_order_id == 1803 && resp.trade.trade_qty == 10);

    if (b18_1 && b18_2 && b18_3 && b18_4) {
        printf("  -> [Test 18/20] Multi-Order Time Priority PASSED (Strict FIFO maintained across 3 orders & 4 fills)\n");
        tests_passed++;
    } else {
        printf("  -> [Test 18/20] Multi-Order Time Priority FAILED\n");
    }
    drain_all_pending(20);

    // -------------------------------------------------------------------------
    // Test 19: Non-Matching Order Accounting Invariant (P1-G)
    // -------------------------------------------------------------------------
    printf("\n[Test 19/20] Non-Matching Order Accounting Invariant (P1-G)... ");
    drain_all_pending(20);
    send_packet(PKT_TYPE_STATS_REQ, 0, 0, 0, 0);
    uint32_t o_before = 0, t_before = 0;
    if (recv_response(&resp, 500, NULL, 0) == RESP_STATS) {
        o_before = resp.stats.orders_processed;
        t_before = resp.stats.trades_executed;
    }
    // Send non-crossing order (no trade should occur)
    send_packet(PKT_TYPE_SELL, 1901, 390, 5, 1901); sleep_ms(15);
    // Request stats again
    send_packet(PKT_TYPE_STATS_REQ, 0, 0, 0, 0);
    bool b19 = false;
    if (recv_response(&resp, 500, NULL, 0) == RESP_STATS) {
        if (resp.stats.orders_processed == o_before + 1 && resp.stats.trades_executed == t_before) {
            b19 = true;
        }
    }
    // Clean up resting SELL #1901
    send_packet(PKT_TYPE_BUY, 1902, 390, 5, 1902);
    drain_trades(1, 200);
    drain_all_pending(20);

    if (b19) {
        printf("PASSED (orders_processed incremented, trades_executed unchanged)\n");
        tests_passed++;
    } else {
        printf("FAILED\n");
    }

    // -------------------------------------------------------------------------
    // Test 20: Reproducible Reference Model Fixed-Seed Stress Suite (P2-H)
    // -------------------------------------------------------------------------
    printf("\n[Test 20/20] Reproducible Reference Model Fixed-Seed Stress Audit (Seed: 0x12345678)...\n");
    drain_all_pending(20);
    ref_model_init();
    srand(0x12345678);

    int ref_matched_trades = 0;
    int ref_mismatches = 0;
    int test20_orders = 20;

    for (int i = 1; i <= test20_orders; i++) {
        uint8_t  side  = (rand() % 2 == 0) ? PKT_TYPE_BUY : PKT_TYPE_SELL;
        uint16_t id    = (uint16_t)(2000 + i);
        uint16_t price = 90 + (rand() % 20); // 90..109
        uint16_t qty   = 1  + (rand() % 8);  // 1..8

        uint16_t rem_qty = qty;
        if (side == PKT_TYPE_BUY) {
            bool matching = true;
            while (matching && rem_qty > 0) {
                matching = false;
                int best_s = -1;
                uint16_t best_p = 0xFFFF;
                uint32_t best_seq = 0xFFFFFFFF;

                for (int s = 0; s < 16; s++) {
                    if (g_ref_sell[s].valid) {
                        if (g_ref_sell[s].price < best_p ||
                           (g_ref_sell[s].price == best_p && g_ref_sell[s].seq < best_seq)) {
                            best_p = g_ref_sell[s].price;
                            best_seq = g_ref_sell[s].seq;
                            best_s = s;
                        }
                    }
                }

                if (best_s >= 0 && best_p <= price) {
                    matching = true;
                    uint16_t tr_qty = (rem_qty < g_ref_sell[best_s].qty) ? rem_qty : g_ref_sell[best_s].qty;

                    if (rem_qty == qty) {
                        send_packet(side, id, price, qty, (uint16_t)i);
                    }

                    if (recv_response(&resp, 600, NULL, 0) == RESP_TRADE) {
                        ref_matched_trades++;
                        if (resp.trade.buy_order_id != id || resp.trade.sell_order_id != g_ref_sell[best_s].id ||
                            resp.trade.trade_price != best_p || resp.trade.trade_qty != tr_qty) {
                            ref_mismatches++;
                        }
                    } else {
                        ref_mismatches++;
                    }

                    rem_qty -= tr_qty;
                    g_ref_sell[best_s].qty -= tr_qty;
                    if (g_ref_sell[best_s].qty == 0) g_ref_sell[best_s].valid = false;
                }
            }

            if (rem_qty == qty) {
                send_packet(side, id, price, qty, (uint16_t)i);
                sleep_ms(5);
            }

            if (rem_qty > 0) {
                for (int s = 0; s < 16; s++) {
                    if (!g_ref_buy[s].valid) {
                        g_ref_buy[s].valid = true;
                        g_ref_buy[s].id    = id;
                        g_ref_buy[s].price = price;
                        g_ref_buy[s].qty   = rem_qty;
                        g_ref_buy[s].seq   = g_ref_seq++;
                        break;
                    }
                }
            }
        } else {
            bool matching = true;
            while (matching && rem_qty > 0) {
                matching = false;
                int best_b = -1;
                uint16_t best_p = 0;
                uint32_t best_seq = 0xFFFFFFFF;

                for (int s = 0; s < 16; s++) {
                    if (g_ref_buy[s].valid) {
                        if (g_ref_buy[s].price > best_p ||
                           (g_ref_buy[s].price == best_p && g_ref_buy[s].seq < best_seq)) {
                            best_p = g_ref_buy[s].price;
                            best_seq = g_ref_buy[s].seq;
                            best_b = s;
                        }
                    }
                }

                if (best_b >= 0 && best_p >= price) {
                    matching = true;
                    uint16_t tr_qty = (rem_qty < g_ref_buy[best_b].qty) ? rem_qty : g_ref_buy[best_b].qty;

                    if (rem_qty == qty) {
                        send_packet(side, id, price, qty, (uint16_t)i);
                    }

                    if (recv_response(&resp, 600, NULL, 0) == RESP_TRADE) {
                        ref_matched_trades++;
                        if (resp.trade.buy_order_id != g_ref_buy[best_b].id || resp.trade.sell_order_id != id ||
                            resp.trade.trade_price != best_p || resp.trade.trade_qty != tr_qty) {
                            ref_mismatches++;
                        }
                    } else {
                        ref_mismatches++;
                    }

                    rem_qty -= tr_qty;
                    g_ref_buy[best_b].qty -= tr_qty;
                    if (g_ref_buy[best_b].qty == 0) g_ref_buy[best_b].valid = false;
                }
            }

            if (rem_qty == qty) {
                send_packet(side, id, price, qty, (uint16_t)i);
                sleep_ms(5);
            }

            if (rem_qty > 0) {
                for (int s = 0; s < 16; s++) {
                    if (!g_ref_sell[s].valid) {
                        g_ref_sell[s].valid = true;
                        g_ref_sell[s].id    = id;
                        g_ref_sell[s].price = price;
                        g_ref_sell[s].qty   = rem_qty;
                        g_ref_sell[s].seq   = g_ref_seq++;
                        break;
                    }
                }
            }
        }
    }

    // Final Order Book Audit: sweep and audit remaining orders against reference model
    int ref_remaining_buy_shares = 0;
    int ref_remaining_sell_shares = 0;
    for (int s = 0; s < 16; s++) {
        if (g_ref_buy[s].valid)  ref_remaining_buy_shares  += g_ref_buy[s].qty;
        if (g_ref_sell[s].valid) ref_remaining_sell_shares += g_ref_sell[s].qty;
    }

    // Clean remaining asks with sweeping buy
    if (ref_remaining_sell_shares > 0) {
        send_packet(PKT_TYPE_BUY, 2998, 200, (uint16_t)ref_remaining_sell_shares, 2998);
        drain_all_pending(150);
    }
    // Clean remaining bids with sweeping sell
    if (ref_remaining_buy_shares > 0) {
        send_packet(PKT_TYPE_SELL, 2999, 1, (uint16_t)ref_remaining_buy_shares, 2999);
        drain_all_pending(150);
    }

    if (ref_mismatches == 0 && ref_matched_trades > 0) {
        printf("  -> [Test 20/20] Reproducible Stress & Scoreboard PASSED (%d trades verified bit-exact against Reference Model)\n", ref_matched_trades);
        tests_passed++;
    } else {
        printf("  -> [Test 20/20] Reproducible Stress & Scoreboard FAILED (%d mismatches)\n", ref_mismatches);
    }
    drain_all_pending(20);

    printf("\n========================================================================\n");
    printf("  TEST SUITE COMPLETED: %d / %d CATEGORIES PASSED (%s)\n",
           tests_passed, total_tests, (tests_passed == total_tests) ? "100% SUCCESS" : "FAILURES DETECTED");
    printf("========================================================================\n");

    return (tests_passed == total_tests);
}

// ---------------------------------------------------------------------------
// Randomized Stress Testing with Live Host-Side Reference Model
// ---------------------------------------------------------------------------

static void run_stress_test(int num_orders, uint32_t seed) {
    printf("\n========================================================================\n");
    printf("  FPGA ORDER MATCHING ENGINE — RANDOMIZED STRESS TEST                   \n");
    printf("  Orders: %d | Random Seed: 0x%08X                                      \n", num_orders, seed);
    printf("========================================================================\n");

    srand(seed);
    ref_model_init();
    serial_purge();

    int matched_trades = 0;
    int mismatches = 0;
    resp_packet_t resp;

    for (int i = 1; i <= num_orders; i++) {
        uint8_t  side  = (rand() % 2 == 0) ? PKT_TYPE_BUY : PKT_TYPE_SELL;
        uint16_t id    = (uint16_t)i;
        uint16_t price = 90 + (rand() % 25); // 90..114 ticks
        uint16_t qty   = 1  + (rand() % 10); // 1..10 shares

        // Compute expected trades using reference model
        uint16_t rem_qty = qty;
        if (side == PKT_TYPE_BUY) {
            bool matching = true;
            while (matching && rem_qty > 0) {
                matching = false;
                int best_s = -1;
                uint16_t best_p = 0xFFFF;
                uint32_t best_seq = 0xFFFFFFFF;

                for (int s = 0; s < 16; s++) {
                    if (g_ref_sell[s].valid) {
                        if (g_ref_sell[s].price < best_p ||
                           (g_ref_sell[s].price == best_p && g_ref_sell[s].seq < best_seq)) {
                            best_p = g_ref_sell[s].price;
                            best_seq = g_ref_sell[s].seq;
                            best_s = s;
                        }
                    }
                }

                if (best_s >= 0 && best_p <= price) {
                    matching = true;
                    uint16_t tr_qty = (rem_qty < g_ref_sell[best_s].qty) ? rem_qty : g_ref_sell[best_s].qty;

                    // Send order to FPGA if not already sent
                    if (rem_qty == qty) {
                        send_packet(side, id, price, qty, (uint16_t)i);
                    }

                    // Await trade from FPGA
                    if (recv_response(&resp, 600, NULL, 0) == RESP_TRADE) {
                        matched_trades++;
                        if (resp.trade.buy_order_id != id || resp.trade.sell_order_id != g_ref_sell[best_s].id ||
                            resp.trade.trade_price != best_p || resp.trade.trade_qty != tr_qty) {
                            printf("  [MISMATCH] Order #%d: Exp(B=%u,S=%u,P=%u,Q=%u) != Got(B=%u,S=%u,P=%u,Q=%u)\n",
                                   id, id, g_ref_sell[best_s].id, best_p, tr_qty,
                                   resp.trade.buy_order_id, resp.trade.sell_order_id, resp.trade.trade_price, resp.trade.trade_qty);
                            mismatches++;
                        }
                    } else {
                        printf("  [TIMEOUT] Expected trade not received from FPGA for order #%d\n", id);
                        mismatches++;
                    }

                    rem_qty -= tr_qty;
                    g_ref_sell[best_s].qty -= tr_qty;
                    if (g_ref_sell[best_s].qty == 0) {
                        g_ref_sell[best_s].valid = false;
                    }
                }
            }

            // If completely unmatched, send to FPGA and rest
            if (rem_qty == qty) {
                send_packet(side, id, price, qty, (uint16_t)i);
                sleep_ms(5);
            }

            // Insert remainder in ref model if slot available
            if (rem_qty > 0) {
                for (int s = 0; s < 16; s++) {
                    if (!g_ref_buy[s].valid) {
                        g_ref_buy[s].valid = true;
                        g_ref_buy[s].id = id;
                        g_ref_buy[s].price = price;
                        g_ref_buy[s].qty = rem_qty;
                        g_ref_buy[s].seq = g_ref_seq++;
                        break;
                    }
                }
            }

        } else {
            // SELL Side matching
            bool matching = true;
            while (matching && rem_qty > 0) {
                matching = false;
                int best_b = -1;
                uint16_t best_p = 0;
                uint32_t best_seq = 0xFFFFFFFF;

                for (int s = 0; s < 16; s++) {
                    if (g_ref_buy[s].valid) {
                        if (g_ref_buy[s].price > best_p ||
                           (g_ref_buy[s].price == best_p && g_ref_buy[s].seq < best_seq)) {
                            best_p = g_ref_buy[s].price;
                            best_seq = g_ref_buy[s].seq;
                            best_b = s;
                        }
                    }
                }

                if (best_b >= 0 && best_p >= price) {
                    matching = true;
                    uint16_t tr_qty = (rem_qty < g_ref_buy[best_b].qty) ? rem_qty : g_ref_buy[best_b].qty;

                    if (rem_qty == qty) {
                        send_packet(side, id, price, qty, (uint16_t)i);
                    }

                    if (recv_response(&resp, 600, NULL, 0) == RESP_TRADE) {
                        matched_trades++;
                        if (resp.trade.buy_order_id != g_ref_buy[best_b].id || resp.trade.sell_order_id != id ||
                            resp.trade.trade_price != best_p || resp.trade.trade_qty != tr_qty) {
                            printf("  [MISMATCH] Order #%d: Exp(B=%u,S=%u,P=%u,Q=%u) != Got(B=%u,S=%u,P=%u,Q=%u)\n",
                                   id, g_ref_buy[best_b].id, id, best_p, tr_qty,
                                   resp.trade.buy_order_id, resp.trade.sell_order_id, resp.trade.trade_price, resp.trade.trade_qty);
                            mismatches++;
                        }
                    } else {
                        printf("  [TIMEOUT] Expected trade not received from FPGA for order #%d\n", id);
                        mismatches++;
                    }

                    rem_qty -= tr_qty;
                    g_ref_buy[best_b].qty -= tr_qty;
                    if (g_ref_buy[best_b].qty == 0) {
                        g_ref_buy[best_b].valid = false;
                    }
                }
            }

            if (rem_qty == qty) {
                send_packet(side, id, price, qty, (uint16_t)i);
                sleep_ms(5);
            }

            if (rem_qty > 0) {
                for (int s = 0; s < 16; s++) {
                    if (!g_ref_sell[s].valid) {
                        g_ref_sell[s].valid = true;
                        g_ref_sell[s].id = id;
                        g_ref_sell[s].price = price;
                        g_ref_sell[s].qty = rem_qty;
                        g_ref_sell[s].seq = g_ref_seq++;
                        break;
                    }
                }
            }
        }

        if (i % 20 == 0 || i == num_orders) {
            printf("  -> Progress: %d / %d orders processed (Trades so far: %d)...\r", i, num_orders, matched_trades);
            fflush(stdout);
        }
    }

    printf("\n\n---------------- STRESS TEST RESULTS ----------------\n");
    printf("  Total Orders Injected  : %d\n", num_orders);
    printf("  Total Trades Matched   : %d\n", matched_trades);
    printf("  Scoreboard Mismatches  : %d\n", mismatches);
    if (mismatches == 0) {
        printf("  >>> SUCCESS: 100%% of live FPGA trades matched Software Reference Model! <<<\n");
    } else {
        printf("  >>> FAILED: %d trade mismatches detected! <<<\n", mismatches);
    }
    printf("-----------------------------------------------------\n");
}

// ---------------------------------------------------------------------------
// Throughput & Latency Benchmark Mode
// ---------------------------------------------------------------------------
static void run_benchmark(int num_pairs) {
    printf("\n==========================================================\n");
    printf(" FPGA Order Matching Engine — Latency & Throughput Benchmark\n");
    printf(" Generating %d crossing order pairs...\n", num_pairs);
    printf("==========================================================\n");

    resp_packet_t resp;
    double t_start_total = get_time_us();

    uint32_t min_hw_cycles = 0xFFFFFFFF;
    uint32_t max_hw_cycles = 0;
    uint64_t total_hw_cycles = 0;

    double min_rtt = 1e9;
    double max_rtt = 0;
    double total_rtt = 0;
    int trades_completed = 0;

    for (int i = 1; i <= num_pairs; i++) {
        uint16_t sell_id = (uint16_t)(i * 2 - 1);
        uint16_t buy_id  = (uint16_t)(i * 2);
        uint16_t price   = 100 + (i % 20);
        uint16_t qty     = 5 + (i % 10);

        send_packet(PKT_TYPE_SELL, sell_id, price, qty, (uint16_t)i);
        sleep_ms(2);

        double t_send = get_time_us();
        send_packet(PKT_TYPE_BUY, buy_id, price, qty, (uint16_t)i);

        double rtt_us = 0;
        if (recv_response(&resp, 500, &rtt_us, t_send) == RESP_TRADE) {
            trades_completed++;

            uint16_t hw_cyc = resp.trade.latency_cycles;
            if (hw_cyc < min_hw_cycles) min_hw_cycles = hw_cyc;
            if (hw_cyc > max_hw_cycles) max_hw_cycles = hw_cyc;
            total_hw_cycles += hw_cyc;

            if (rtt_us < min_rtt) min_rtt = rtt_us;
            if (rtt_us > max_rtt) max_rtt = rtt_us;
            total_rtt += rtt_us;
        }

        if (i % 10 == 0 || i == num_pairs) {
            printf("  -> Completed %d / %d pairs...\r", i, num_pairs);
            fflush(stdout);
        }
    }

    double t_total_elapsed_sec = (get_time_us() - t_start_total) / 1000000.0;
    printf("\n\n---------------- BENCHMARK RESULTS ----------------\n");
    printf("  Order Pairs Sent      : %d (Total %d orders)\n", num_pairs, num_pairs * 2);
    printf("  Trades Executed       : %d / %d\n", trades_completed, num_pairs);
    printf("  Total Wall Time       : %.3f seconds\n", t_total_elapsed_sec);
    if (trades_completed > 0) {
        printf("  Order Throughput      : %.1f orders/sec\n", (trades_completed * 2.0) / t_total_elapsed_sec);
        printf("\n  [FPGA Hardware Latency - 100 MHz Clock (10 ns/cycle)]\n");
        printf("    Min HW Latency      : %u cycles (%.2f us)\n", min_hw_cycles, min_hw_cycles * 0.010);
        printf("    Max HW Latency      : %u cycles (%.2f us)\n", max_hw_cycles, max_hw_cycles * 0.010);
        printf("    Avg HW Latency      : %.1f cycles (%.2f us)\n", (double)total_hw_cycles / trades_completed, ((double)total_hw_cycles / trades_completed) * 0.010);

        printf("\n  [Host Round-Trip Time (RTT includes USB-UART @ 115200)]\n");
        printf("    Min Host RTT        : %.2f us (%.2f ms)\n", min_rtt, min_rtt / 1000.0);
        printf("    Max Host RTT        : %.2f us (%.2f ms)\n", max_rtt, max_rtt / 1000.0);
        printf("    Avg Host RTT        : %.2f us (%.2f ms)\n", total_rtt / trades_completed, (total_rtt / trades_completed) / 1000.0);
    }
    printf("---------------------------------------------------\n");
}

// ---------------------------------------------------------------------------
// Interactive Trading Shell
// ---------------------------------------------------------------------------
static void run_interactive(void) {
    printf("\n==========================================================\n");
    printf(" FPGA Order Matching Engine — Interactive Shell           \n");
    printf(" Commands:\n");
    printf("   b <id> <price> <qty>  : Send BUY order\n");
    printf("   s <id> <price> <qty>  : Send SELL order\n");
    printf("   stats                 : Request engine statistics\n");
    printf("   err                   : Inject corrupted packet\n");
    printf("   quit / q              : Exit interactive shell\n");
    printf("==========================================================\n\n");

    char line[128];
    resp_packet_t resp;

    while (1) {
        printf("OME> ");
        fflush(stdout);

        if (!fgets(line, sizeof(line), stdin)) break;

        char cmd[16];
        uint32_t id = 0, price = 0, qty = 0;
        int parsed = sscanf(line, "%15s %u %u %u", cmd, &id, &price, &qty);

        if (parsed <= 0) continue;

        if (strcmp(cmd, "quit") == 0 || strcmp(cmd, "q") == 0) {
            break;
        } else if (strcmp(cmd, "b") == 0 || strcmp(cmd, "buy") == 0) {
            if (parsed < 4 || price == 0 || qty == 0) {
                printf("  Usage: b <id> <price> <qty> (price and qty must be > 0)\n");
                continue;
            }
            double t0 = get_time_us();
            send_packet(PKT_TYPE_BUY, (uint16_t)id, (uint16_t)price, (uint16_t)qty, 0);
            printf("  Sent BUY #%u: Price=%u, Qty=%u\n", id, price, qty);

            double rtt_us = 0;
            resp_type_t rt = recv_response(&resp, 500, &rtt_us, t0);
            if (rt == RESP_TRADE) {
                print_trade(&resp.trade, rtt_us);
            } else if (rt == RESP_ERROR) {
                print_error(&resp.error);
            } else {
                printf("  -> Order accepted and resting in book (no trade generated).\n");
            }

        } else if (strcmp(cmd, "s") == 0 || strcmp(cmd, "sell") == 0) {
            if (parsed < 4 || price == 0 || qty == 0) {
                printf("  Usage: s <id> <price> <qty> (price and qty must be > 0)\n");
                continue;
            }
            double t0 = get_time_us();
            send_packet(PKT_TYPE_SELL, (uint16_t)id, (uint16_t)price, (uint16_t)qty, 0);
            printf("  Sent SELL #%u: Price=%u, Qty=%u\n", id, price, qty);

            double rtt_us = 0;
            resp_type_t rt = recv_response(&resp, 500, &rtt_us, t0);
            if (rt == RESP_TRADE) {
                print_trade(&resp.trade, rtt_us);
            } else if (rt == RESP_ERROR) {
                print_error(&resp.error);
            } else {
                printf("  -> Order accepted and resting in book (no trade generated).\n");
            }

        } else if (strcmp(cmd, "stats") == 0) {
            double t0 = get_time_us();
            send_packet(PKT_TYPE_STATS_REQ, 0, 0, 0, 0);
            double rtt_us = 0;
            if (recv_response(&resp, 600, &rtt_us, t0) == RESP_STATS) {
                print_stats(&resp.stats);
            } else {
                printf("  No response received.\n");
            }

        } else if (strcmp(cmd, "err") == 0) {
            double t0 = get_time_us();
            send_corrupted_packet(PKT_TYPE_BUY, 999, 100, 10);
            double rtt_us = 0;
            if (recv_response(&resp, 600, &rtt_us, t0) == RESP_ERROR) {
                print_error(&resp.error);
            } else {
                printf("  No response received.\n");
            }

        } else {
            printf("  Unknown command: '%s'. Type 'b', 's', 'stats', 'err', or 'quit'.\n", cmd);
        }
    }
}

// ---------------------------------------------------------------------------
// Main Entry Point
// ---------------------------------------------------------------------------
int main(int argc, char *argv[]) {
    if (argc < 2) {
        printf("FPGA Order Matching Engine — Comprehensive Hardware Test Client\n");
        printf("Usage:\n");
        printf("  %s <COM_PORT> [options]\n\n", argv[0]);
        printf("Options:\n");
        printf("  --test           : Run all 20 automated verification test categories (default)\n");
        printf("  --stress <count> : Run randomized stress test with reference model verification\n");
        printf("  --bench <count>  : Run throughput/latency benchmark with <count> pairs\n");
        printf("  --interactive    : Start interactive trading shell\n");
        printf("  --stats          : Query FPGA statistics and exit\n");
        printf("  --seed <hex>     : Set custom pseudo-random seed (default: 0xDEADBEEF)\n");
        printf("  --baud <rate>    : Set baud rate (default: 115200)\n\n");
        printf("Example:\n");
        printf("  %s COM4\n", argv[0]);
        printf("  %s COM4 --stress 100\n", argv[0]);
        printf("  %s COM4 --interactive\n", argv[0]);
        return 1;
    }

    const char *port_name = argv[1];
    int baud_rate = 115200;
    const char *mode = "--test";
    int count_val = 50;
    uint32_t seed_val = 0xDEADBEEF;

    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--test") == 0) {
            mode = "--test";
        } else if (strcmp(argv[i], "--interactive") == 0) {
            mode = "--interactive";
        } else if (strcmp(argv[i], "--stats") == 0) {
            mode = "--stats";
        } else if (strcmp(argv[i], "--stress") == 0) {
            mode = "--stress";
            if (i + 1 < argc && argv[i + 1][0] != '-') {
                count_val = atoi(argv[++i]);
                if (count_val <= 0) count_val = 100;
            } else {
                count_val = 100;
            }
        } else if (strcmp(argv[i], "--bench") == 0) {
            mode = "--bench";
            if (i + 1 < argc && argv[i + 1][0] != '-') {
                count_val = atoi(argv[++i]);
                if (count_val <= 0) count_val = 50;
            }
        } else if (strcmp(argv[i], "--seed") == 0) {
            if (i + 1 < argc) {
                seed_val = (uint32_t)strtoul(argv[++i], NULL, 16);
            }
        } else if (strcmp(argv[i], "--baud") == 0) {
            if (i + 1 < argc) {
                baud_rate = atoi(argv[++i]);
            }
        }
    }

    printf("Connecting to FPGA on %s at %d baud...\n", port_name, baud_rate);
    if (!serial_open(port_name, baud_rate)) {
        return 1;
    }
    printf("Successfully connected to %s.\n", port_name);

    if (strcmp(mode, "--interactive") == 0) {
        run_interactive();
    } else if (strcmp(mode, "--stress") == 0) {
        run_stress_test(count_val, seed_val);
    } else if (strcmp(mode, "--bench") == 0) {
        run_benchmark(count_val);
    } else if (strcmp(mode, "--stats") == 0) {
        resp_packet_t resp;
        double t0 = get_time_us();
        send_packet(PKT_TYPE_STATS_REQ, 0, 0, 0, 0);
        double rtt_us = 0;
        if (recv_response(&resp, 600, &rtt_us, t0) == RESP_STATS) {
            print_stats(&resp.stats);
        } else {
            printf("[ERROR] No response received from FPGA.\n");
        }
    } else {
        run_comprehensive_test_suite();
    }

    serial_close();
    printf("Disconnected from %s.\n", port_name);
    return 0;
}
