// =============================================================================
// File        : host/me_interactive.c
// Project     : FPGA Low-Latency Order Matching Engine
// Purpose     : Interactive Manual Order Entry & Testing CLI
//               Allows the user to manually enter BUY/SELL orders with custom
//               ID, Side, Price, and Quantity from the terminal.
//               Executes trades against resting orders in the engine, displays
//               order and trade details in column format, and shows live
//               order-book state tables.
//               NO HARDCODED ORDERS: 100% driven by interactive user input.
// =============================================================================

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <ctype.h>
#include <time.h>

#ifdef _WIN32
#include <windows.h>
#include <conio.h>
#else
#include <unistd.h>
#include <fcntl.h>
#include <termios.h>
#include <errno.h>
#endif

#include "me_protocol.h"

#define MAX_BOOK_DEPTH 16

typedef struct {
    uint16_t order_id;
    uint16_t price;
    uint16_t qty;
    uint32_t seq;
    bool     valid;
} book_slot_t;

static book_slot_t g_buy_book[MAX_BOOK_DEPTH];
static book_slot_t g_sell_book[MAX_BOOK_DEPTH];
static int         g_buy_count  = 0;
static int         g_sell_count = 0;
static uint32_t    g_order_seq  = 1;
static uint16_t    g_next_auto_id = 101;

static bool g_sim_mode = false;
static uint32_t g_sim_orders_processed = 0;
static uint32_t g_sim_trades_executed  = 0;
static uint32_t g_sim_active_cycles    = 0;
static double   g_session_start_us     = 0.0;
static double   g_last_order_end_us    = 0.0;
static uint32_t g_session_orders_count = 0;

static double get_time_us(void) {
#ifdef _WIN32
    static LARGE_INTEGER freq;
    static bool init = false;
    if (!init) { QueryPerformanceFrequency(&freq); init = true; }
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return ((double)t.QuadPart * 1000000.0) / (double)freq.QuadPart;
#else
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (double)tv.tv_sec * 1000000.0 + (double)tv.tv_usec;
#endif
}

#ifdef _WIN32
static HANDLE g_hSerial = INVALID_HANDLE_VALUE;
#else
static int g_serial_fd = -1;
#endif

// (sleep_ms removed or used where needed)

// -----------------------------------------------------------------------------
// Serial Transport (Hardware UART)
// -----------------------------------------------------------------------------
static bool serial_open(const char *port_name, int baud_rate) {
#ifdef _WIN32
    char full_name[64];
    if (strncmp(port_name, "\\\\.\\", 4) != 0 && strncmp(port_name, "COM", 3) == 0) {
        snprintf(full_name, sizeof(full_name), "\\\\.\\%s", port_name);
    } else {
        snprintf(full_name, sizeof(full_name), "%s", port_name);
    }

    g_hSerial = CreateFileA(full_name, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (g_hSerial == INVALID_HANDLE_VALUE) {
        fprintf(stderr, "Error: Could not open serial port %s\n", full_name);
        return false;
    }

    DCB dcb;
    memset(&dcb, 0, sizeof(dcb));
    dcb.DCBlength = sizeof(dcb);
    if (!GetCommState(g_hSerial, &dcb)) return false;

    dcb.BaudRate = baud_rate;
    dcb.ByteSize = 8;
    dcb.StopBits = ONESTOPBIT;
    dcb.Parity   = NOPARITY;
    dcb.fBinary  = TRUE;
    dcb.fDtrControl = DTR_CONTROL_ENABLE;
    dcb.fRtsControl = RTS_CONTROL_ENABLE;
    if (!SetCommState(g_hSerial, &dcb)) return false;

    COMMTIMEOUTS to;
    to.ReadIntervalTimeout         = 20;
    to.ReadTotalTimeoutMultiplier  = 2;
    to.ReadTotalTimeoutConstant    = 50;
    to.WriteTotalTimeoutMultiplier = 1;
    to.WriteTotalTimeoutConstant   = 50;
    SetCommTimeouts(g_hSerial, &to);
    PurgeComm(g_hSerial, PURGE_RXCLEAR | PURGE_TXCLEAR);
    return true;
#else
    g_serial_fd = open(port_name, O_RDWR | O_NOCTTY | O_SYNC);
    if (g_serial_fd < 0) return false;
    struct termios tty;
    memset(&tty, 0, sizeof(tty));
    cfsetospeed(&tty, B115200);
    cfsetispeed(&tty, B115200);
    tty.c_cflag = (tty.c_cflag & ~CSIZE) | CS8;
    tty.c_cflag |= (CLOCAL | CREAD);
    tty.c_cflag &= ~(PARENB | PARODD);
    tty.c_cflag &= ~CSTOPB;
    tty.c_cflag &= ~CRTSCTS;
    tty.c_iflag &= ~(IXON | IXOFF | IXANY);
    tty.c_lflag = 0;
    tty.c_oflag = 0;
    tty.c_cc[VMIN]  = 0;
    tty.c_cc[VTIME] = 1;
    tcsetattr(g_serial_fd, TCSANOW, &tty);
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

static int serial_read_bytes(uint8_t *buf, int max_len, int timeout_ms) {
    if (g_sim_mode) return 0;
#ifdef _WIN32
    DWORD start = GetTickCount();
    int received = 0;
    while (received < max_len && (int)(GetTickCount() - start) < timeout_ms) {
        DWORD read = 0;
        if (ReadFile(g_hSerial, buf + received, max_len - received, &read, NULL) && read > 0) {
            received += read;
        } else {
            Sleep(1);
        }
    }
    return received;
#else
    int received = 0;
    int waited_ms = 0;
    while (received < max_len && waited_ms < timeout_ms) {
        int n = read(g_serial_fd, buf + received, max_len - received);
        if (n > 0) received += n;
        else { usleep(1000); waited_ms++; }
    }
    return received;
#endif
}

static bool serial_write_bytes(const uint8_t *buf, int len) {
    if (g_sim_mode) return true;
#ifdef _WIN32
    DWORD written = 0;
    return (WriteFile(g_hSerial, buf, len, &written, NULL) && (int)written == len);
#else
    return (write(g_serial_fd, buf, len) == len);
#endif
}

// -----------------------------------------------------------------------------
// Protocol Packet Reception & Decoding
// -----------------------------------------------------------------------------
typedef enum {
    RESP_NONE = 0,
    RESP_TRADE,
    RESP_STATS,
    RESP_ERROR,
    RESP_STATUS
} resp_type_t;

typedef union {
    pkt_fpga_trade_t  trade;
    pkt_fpga_stats_t  stats;
    pkt_fpga_error_t  error;
    pkt_fpga_status_t status_pkt;
} resp_pkt_t;

static resp_type_t recv_packet(resp_pkt_t *out, int timeout_ms) {
    if (g_sim_mode) return RESP_NONE;
    uint8_t hdr = 0;
    while (true) {
        if (serial_read_bytes(&hdr, 1, timeout_ms) != 1) return RESP_NONE;
        if (hdr == PKT_HEADER_TRADE || hdr == PKT_HEADER_STATS ||
            hdr == PKT_HEADER_ERROR || hdr == PKT_HEADER_STATUS) break;
    }

    if (hdr == PKT_HEADER_TRADE) {
        out->trade.header = hdr;
        if (serial_read_bytes((uint8_t *)&out->trade + 1, PKT_SIZE_FPGA_TRADE - 1, timeout_ms) != PKT_SIZE_FPGA_TRADE - 1)
            return RESP_NONE;
        uint8_t c = me_calc_checksum((uint8_t *)&out->trade + 1, 12);
        if (c != out->trade.checksum) return RESP_NONE;
        out->trade.buy_order_id   = me_ntohs(out->trade.buy_order_id);
        out->trade.sell_order_id  = me_ntohs(out->trade.sell_order_id);
        out->trade.trade_price    = me_ntohs(out->trade.trade_price);
        out->trade.trade_qty      = me_ntohs(out->trade.trade_qty);
        out->trade.latency_cycles = me_ntohl(out->trade.latency_cycles);
        return RESP_TRADE;
    } else if (hdr == PKT_HEADER_STATS) {
        out->stats.header = hdr;
        if (serial_read_bytes((uint8_t *)&out->stats + 1, PKT_SIZE_FPGA_STATS - 1, timeout_ms) != PKT_SIZE_FPGA_STATS - 1)
            return RESP_NONE;
        uint8_t c = me_calc_checksum((uint8_t *)&out->stats + 1, 12);
        if (c != out->stats.checksum) return RESP_NONE;
        out->stats.orders_processed = me_ntohl(out->stats.orders_processed);
        out->stats.trades_executed  = me_ntohl(out->stats.trades_executed);
        out->stats.active_cycles    = me_ntohl(out->stats.active_cycles);
        return RESP_STATS;
    } else if (hdr == PKT_HEADER_ERROR) {
        out->error.header = hdr;
        if (serial_read_bytes((uint8_t *)&out->error + 1, PKT_SIZE_FPGA_ERROR - 1, timeout_ms) != PKT_SIZE_FPGA_ERROR - 1)
            return RESP_NONE;
        out->error.order_id = me_ntohs(out->error.order_id);
        return RESP_ERROR;
    } else if (hdr == PKT_HEADER_STATUS) {
        out->status_pkt.header = hdr;
        if (serial_read_bytes((uint8_t *)&out->status_pkt + 1, PKT_SIZE_FPGA_STATUS - 1, timeout_ms) != PKT_SIZE_FPGA_STATUS - 1)
            return RESP_NONE;
        uint8_t c = me_calc_checksum((uint8_t *)&out->status_pkt + 1, 8);
        if (c != out->status_pkt.checksum) return RESP_NONE;
        out->status_pkt.switches       = me_ntohs(out->status_pkt.switches);
        out->status_pkt.last_trade_val = me_ntohl(out->status_pkt.last_trade_val);
        return RESP_STATUS;
    }
    return RESP_NONE;
}

static bool query_fpga_stats(uint32_t *orders, uint32_t *trades, uint32_t *active_cycles) {
    if (g_sim_mode) {
        if (orders) *orders = g_sim_orders_processed;
        if (trades) *trades = g_sim_trades_executed;
        if (active_cycles) *active_cycles = g_sim_active_cycles;
        return true;
    }
    pkt_host_order_t pkt;
    memset(&pkt, 0, sizeof(pkt));
    pkt.header   = PKT_HEADER_IN;
    pkt.type     = PKT_TYPE_STATS_REQ;
    pkt.checksum = me_calc_checksum(&pkt.type, 9);
    if (!serial_write_bytes((const uint8_t *)&pkt, sizeof(pkt))) return false;

    resp_pkt_t r;
    if (recv_packet(&r, 300) == RESP_STATS) {
        if (orders) *orders = r.stats.orders_processed;
        if (trades) *trades = r.stats.trades_executed;
        if (active_cycles) *active_cycles = r.stats.active_cycles;
        return true;
    }
    return false;
}

static void print_throughput_report(void) {
    uint32_t orders = 0, trades = 0, active_cycles = 0;
    if (!query_fpga_stats(&orders, &trades, &active_cycles)) {
        printf("  [WARNING] Unable to read performance counters from FPGA.\n");
        return;
    }

    double elapsed_ms = 0.0;
    if (g_session_start_us > 0.0 && g_last_order_end_us >= g_session_start_us) {
        elapsed_ms = (g_last_order_end_us - g_session_start_us) / 1000.0;
    }

    printf("\n========================================================================================\n");
    printf("  SYSTEM THROUGHPUT & PERFORMANCE REPORT (Approach 1: Hardware Perf Counters)\n");
    printf("----------------------------------------------------------------------------------------\n");
    printf("  1. Pure Hardware Core Throughput (TP_core):\n");
    printf("     • Engine Clock Frequency      : 100.00 MHz (Clock Period = 10.00 ns)\n");
    printf("     • Orders Processed (N_orders) : %u orders\n", orders);
    printf("     • Trades Executed (N_trades)  : %u trades\n", trades);
    printf("     • Active Core Cycles (C_act)  : %u clock cycles (%.3f us active execution time)\n",
           active_cycles, (double)active_cycles * 0.010);

    if (active_cycles > 0 && orders > 0) {
        double tp_core_mops = ((double)orders / (double)active_cycles) * 100.0;
        double cyc_per_order = (double)active_cycles / (double)orders;
        double trade_rate_mtrades = ((double)trades / (double)active_cycles) * 100.0;
        printf("     • Core Processing Throughput  : %.3f MOPS (Million Orders/sec)  [%.1f cyc/order]\n",
               tp_core_mops, cyc_per_order);
        printf("     • Core Trade Generation Rate  : %.3f MTrades/sec (Million Trades/sec)\n",
               trade_rate_mtrades);
    } else {
        printf("     • Core Processing Throughput  : N/A (No active cycles recorded)\n");
    }

    printf("\n  2. End-to-End System Throughput (TP_sys):\n");
    printf("     • Total Wall Elapsed Time     : %.2f ms (%.4f seconds across UART + FPGA + Host)\n",
           elapsed_ms, elapsed_ms / 1000.0);
    if (elapsed_ms > 0.0 && orders > 0) {
        double tp_sys_ops = ((double)orders / (elapsed_ms / 1000.0));
        double uart_baud = 115200.0;
        double uart_bytes_per_order = 11.0;
        double uart_bits_per_byte = 10.0; // 1 start, 8 data, 1 stop
        double uart_theoretical_max = uart_baud / (uart_bytes_per_order * uart_bits_per_byte); // ~1047.27 orders/sec
        double link_utilization = (tp_sys_ops / uart_theoretical_max) * 100.0;
        printf("     • Sustained System Rate       : %.2f Orders/sec\n", tp_sys_ops);
        printf("     • UART 115,200 Baud Limit     : %.2f Orders/sec (11 bytes/order line limit)\n",
               uart_theoretical_max);
        printf("     • Physical Link Utilization   : %.2f %% of UART channel capacity\n",
               link_utilization > 100.0 ? 100.0 : link_utilization);
    } else {
        printf("     • Sustained System Rate       : N/A\n");
    }
    printf("========================================================================================\n\n");
}

static bool query_fpga_status(uint16_t *switches, bool *stall, bool *book_rst, uint32_t *trade_val) {
    if (g_sim_mode) {
        if (switches) *switches = 0;
        if (stall) *stall = false;
        if (book_rst) *book_rst = false;
        if (trade_val) *trade_val = 0;
        return true;
    }
    pkt_host_order_t pkt;
    memset(&pkt, 0, sizeof(pkt));
    pkt.header   = PKT_HEADER_IN;
    pkt.type     = PKT_TYPE_STATUS_REQ;
    pkt.checksum = me_calc_checksum(&pkt.type, 9);
    if (!serial_write_bytes((const uint8_t *)&pkt, sizeof(pkt))) return false;

    resp_pkt_t r;
    if (recv_packet(&r, 100) == RESP_STATUS) {
        if (switches) *switches = r.status_pkt.switches;
        if (stall) *stall = (r.status_pkt.stall_active != 0);
        if (book_rst) *book_rst = (r.status_pkt.book_rst_active != 0);
        if (trade_val) *trade_val = r.status_pkt.last_trade_val;
        return true;
    }
    return false;
}

static const char *get_error_name(uint8_t code) {
    switch (code) {
        case ERR_CODE_BAD_CHECKSUM:  return "BAD_CHECKSUM (XOR mismatch)";
        case ERR_CODE_INVALID_TYPE:  return "INVALID_TYPE (Unknown packet type)";
        case ERR_CODE_ZERO_PQ:       return "ZERO_PQ (Zero price or quantity)";
        case ERR_CODE_TIMEOUT:       return "TIMEOUT (Byte timeout in UART)";
        case ERR_CODE_FIFO_OVERFLOW: return "FIFO_OVERFLOW (Input FIFO full)";
        case ERR_CODE_BOOK_FULL:     return "BOOK_FULL (Order book capacity exceeded)";
        default:                     return "UNKNOWN_ERROR";
    }
}

// -----------------------------------------------------------------------------
// Local Order Book Tracker & Display
// -----------------------------------------------------------------------------
static void clear_local_book(void) {
    memset(g_buy_book, 0, sizeof(g_buy_book));
    memset(g_sell_book, 0, sizeof(g_sell_book));
    g_buy_count  = 0;
    g_sell_count = 0;
}

static void display_order_book(const char *title) {
    printf("\n========================================================================================\n");
    printf("  %s\n", title ? title : "CURRENT LIVE ORDER BOOK STATE");
    printf("----------------------------------------------------------------------------------------\n");
    printf("  SLOT  | BUY BOOK (BIDS - Highest Price First) | SELL BOOK (ASKS - Lowest Price First) \n");
    printf("  ------+---------------------------------------+---------------------------------------\n");

    int max_rows = (g_buy_count > g_sell_count) ? g_buy_count : g_sell_count;
    if (max_rows == 0) {
        printf("   --   | (book is empty)                       | (book is empty)                       \n");
    } else {
        for (int i = 0; i < max_rows; i++) {
            char buy_str[64] = "(empty)";
            char sell_str[64] = "(empty)";

            if (i < g_buy_count && g_buy_book[i].valid) {
                snprintf(buy_str, sizeof(buy_str), "Order #%-5u | Qty: %-4u | Price: %-5u",
                         g_buy_book[i].order_id, g_buy_book[i].qty, g_buy_book[i].price);
            }
            if (i < g_sell_count && g_sell_book[i].valid) {
                snprintf(sell_str, sizeof(sell_str), "Order #%-5u | Qty: %-4u | Price: %-5u",
                         g_sell_book[i].order_id, g_sell_book[i].qty, g_sell_book[i].price);
            }

            printf("  [%2d]  | %-37s | %-37s \n", i, buy_str, sell_str);
        }
    }
    printf("========================================================================================\n");
    printf("  CAPACITY OCCUPANCY : BUY = %d / %d, SELL = %d / %d  (Total Resting: %d)\n",
           g_buy_count, MAX_BOOK_DEPTH, g_sell_count, MAX_BOOK_DEPTH, g_buy_count + g_sell_count);
    printf("  FPGA LED INDICATORS: LED10 (BUY non-empty) = %s, LED11 (SELL non-empty) = %s\n",
           (g_buy_count > 0) ? "ON " : "OFF", (g_sell_count > 0) ? "ON " : "OFF");
    printf("========================================================================================\n\n");
    fflush(stdout);
}

// -----------------------------------------------------------------------------
// Reference Matching Simulation Engine (When --sim is used or for local tracking)
// -----------------------------------------------------------------------------
typedef struct {
    uint16_t buy_id;
    uint16_t sell_id;
    uint16_t price;
    uint16_t qty;
    uint32_t latency;
} trade_event_t;

#define MAX_TRADES_PER_ORDER 16
static trade_event_t g_sim_trades[MAX_TRADES_PER_ORDER];
static int           g_sim_trade_count = 0;

static int process_order_in_book(uint8_t side, uint16_t id, uint16_t price, uint16_t qty, uint8_t *err_code) {
    if (err_code) *err_code = 0;
    g_sim_trade_count = 0;

    if (price == 0 || qty == 0) {
        if (err_code) *err_code = ERR_CODE_ZERO_PQ;
        return 0;
    }

    uint16_t rem_qty = qty;

    if (side == PKT_TYPE_BUY) {
        // Match against SELL book (Lowest price first)
        while (rem_qty > 0 && g_sell_count > 0) {
            int best_idx = -1;
            uint16_t best_price = 0xFFFF;
            uint32_t best_seq   = 0xFFFFFFFF;

            for (int i = 0; i < g_sell_count; i++) {
                if (g_sell_book[i].valid) {
                    if (g_sell_book[i].price < best_price ||
                       (g_sell_book[i].price == best_price && g_sell_book[i].seq < best_seq)) {
                        best_price = g_sell_book[i].price;
                        best_seq   = g_sell_book[i].seq;
                        best_idx   = i;
                    }
                }
            }

            if (best_idx < 0 || best_price > price) {
                break; // No crossing price match
            }

            // Cross detected! Execute trade at resting SELL price
            uint16_t match_qty = (rem_qty < g_sell_book[best_idx].qty) ? rem_qty : g_sell_book[best_idx].qty;
            if (g_sim_trade_count < MAX_TRADES_PER_ORDER) {
                g_sim_trades[g_sim_trade_count].buy_id  = id;
                g_sim_trades[g_sim_trade_count].sell_id = g_sell_book[best_idx].order_id;
                g_sim_trades[g_sim_trade_count].price   = best_price; // Resting price priority
                g_sim_trades[g_sim_trade_count].qty     = match_qty;
                g_sim_trades[g_sim_trade_count].latency = 4; // 4 clock cycles in pipelined engine
                g_sim_trade_count++;
            }

            rem_qty -= match_qty;
            g_sell_book[best_idx].qty -= match_qty;

            if (g_sell_book[best_idx].qty == 0) {
                // Remove filled order and compact
                for (int i = best_idx; i < g_sell_count - 1; i++) {
                    g_sell_book[i] = g_sell_book[i+1];
                }
                g_sell_count--;
                g_sell_book[g_sell_count].valid = false;
            }
        }

        // Remainder rests in BUY book (Highest price first)
        if (rem_qty > 0) {
            if (g_buy_count >= MAX_BOOK_DEPTH) {
                if (err_code) *err_code = ERR_CODE_BOOK_FULL;
            } else {
                int pos = g_buy_count;
                for (int i = 0; i < g_buy_count; i++) {
                    if (price > g_buy_book[i].price) {
                        pos = i;
                        break;
                    }
                }
                for (int i = g_buy_count; i > pos; i--) {
                    g_buy_book[i] = g_buy_book[i-1];
                }
                g_buy_book[pos].order_id = id;
                g_buy_book[pos].price    = price;
                g_buy_book[pos].qty      = rem_qty;
                g_buy_book[pos].seq      = g_order_seq++;
                g_buy_book[pos].valid    = true;
                g_buy_count++;
            }
        }
    } else {
        // Incoming SELL: Match against BUY book (Highest price first)
        while (rem_qty > 0 && g_buy_count > 0) {
            int best_idx = -1;
            uint16_t best_price = 0;
            uint32_t best_seq   = 0xFFFFFFFF;

            for (int i = 0; i < g_buy_count; i++) {
                if (g_buy_book[i].valid) {
                    if (g_buy_book[i].price > best_price ||
                       (g_buy_book[i].price == best_price && g_buy_book[i].seq < best_seq)) {
                        best_price = g_buy_book[i].price;
                        best_seq   = g_buy_book[i].seq;
                        best_idx   = i;
                    }
                }
            }

            if (best_idx < 0 || best_price < price) {
                break; // No crossing price match
            }

            // Cross detected! Execute trade at resting BUY price
            uint16_t match_qty = (rem_qty < g_buy_book[best_idx].qty) ? rem_qty : g_buy_book[best_idx].qty;
            if (g_sim_trade_count < MAX_TRADES_PER_ORDER) {
                g_sim_trades[g_sim_trade_count].buy_id  = g_buy_book[best_idx].order_id;
                g_sim_trades[g_sim_trade_count].sell_id = id;
                g_sim_trades[g_sim_trade_count].price   = best_price; // Resting price priority
                g_sim_trades[g_sim_trade_count].qty     = match_qty;
                g_sim_trades[g_sim_trade_count].latency = 4; // 4 clock cycles
                g_sim_trade_count++;
            }

            rem_qty -= match_qty;
            g_buy_book[best_idx].qty -= match_qty;

            if (g_buy_book[best_idx].qty == 0) {
                // Remove filled order and compact
                for (int i = best_idx; i < g_buy_count - 1; i++) {
                    g_buy_book[i] = g_buy_book[i+1];
                }
                g_buy_count--;
                g_buy_book[g_buy_count].valid = false;
            }
        }

        // Remainder rests in SELL book (Lowest price first)
        if (rem_qty > 0) {
            if (g_sell_count >= MAX_BOOK_DEPTH) {
                if (err_code) *err_code = ERR_CODE_BOOK_FULL;
            } else {
                int pos = g_sell_count;
                for (int i = 0; i < g_sell_count; i++) {
                    if (price < g_sell_book[i].price) {
                        pos = i;
                        break;
                    }
                }
                for (int i = g_sell_count; i > pos; i--) {
                    g_sell_book[i] = g_sell_book[i-1];
                }
                g_sell_book[pos].order_id = id;
                g_sell_book[pos].price    = price;
                g_sell_book[pos].qty      = rem_qty;
                g_sell_book[pos].seq      = g_order_seq++;
                g_sell_book[pos].valid    = true;
                g_sell_count++;
            }
        }
    }

    return g_sim_trade_count;
}

// -----------------------------------------------------------------------------
// Order Dispatch & Processing
// -----------------------------------------------------------------------------
static void submit_manual_order(uint8_t side, uint16_t id, uint16_t price, uint16_t qty) {
    if (g_session_start_us == 0.0) {
        g_session_start_us = get_time_us();
    }
    g_session_orders_count++;
    printf("\n  >>> [ORDER ENTERED]  ID: %-6u | Side: %-4s | Qty: %-5u | Price: %-5u\n",
           id, (side == PKT_TYPE_BUY) ? "BUY " : "SELL", qty, price);
    fflush(stdout);

    if (g_sim_mode) {
        // Simulation processing
        uint8_t err = 0;
        int trades = process_order_in_book(side, id, price, qty, &err);
        if (err != 0) {
            printf("  !!! [REJECTED] Error Code 0x%02X (%s) for Order ID: %u\n",
                   err, get_error_name(err), id);
        } else if (trades > 0) {
            for (int i = 0; i < trades; i++) {
                printf("  <<< [TRADE EXECUTED] BuyID: %-5u | SellID: %-5u | Price: %-5u | Qty: %-5u | Latency: %u cyc (%.2f us)\n",
                       g_sim_trades[i].buy_id, g_sim_trades[i].sell_id,
                       g_sim_trades[i].price, g_sim_trades[i].qty,
                       g_sim_trades[i].latency, g_sim_trades[i].latency * 0.010);
            }
        } else {
            printf("  --- [RESTING] Order #%u rests in %s book. No eligible crossing counterparty.\n",
                   id, (side == PKT_TYPE_BUY) ? "BUY " : "SELL");
        }
        if (err == 0) {
            g_sim_orders_processed++;
            g_sim_trades_executed += trades;
            g_sim_active_cycles += (trades > 0) ? (trades * 4) : 1;
        }
        g_last_order_end_us = get_time_us();
        display_order_book(NULL);
        return;
    }

    // Hardware FPGA transmission
    // Check stall state first
    uint16_t sw = 0;
    bool stall = false, book_rst = false;
    uint32_t last_val = 0;
    if (query_fpga_status(&sw, &stall, &book_rst, &last_val) && stall) {
        printf("  [WARNING] FPGA is currently STALLED (SW15 / btnD active)!\n");
        printf("            Order will be queued in UART/FIFO or accepted once stall is released.\n");
    }

    pkt_host_order_t pkt;
    pkt.header    = PKT_HEADER_IN;
    pkt.type      = side;
    pkt.order_id  = me_htons(id);
    pkt.price     = me_htons(price);
    pkt.quantity  = me_htons(qty);
    pkt.timestamp = me_htons(0);
    pkt.checksum  = me_calc_checksum(&pkt.type, 9);

    if (!serial_write_bytes((const uint8_t *)&pkt, sizeof(pkt))) {
        fprintf(stderr, "  [ERROR] Failed to transmit packet to FPGA serial port.\n");
        return;
    }

    // Listen for responses (trades or errors)
    int trades_received = 0;
    bool error_received = false;
    int timeout_ms = 400; // 400 ms timeout window

    while (true) {
        resp_pkt_t r;
        resp_type_t t = recv_packet(&r, timeout_ms);
        if (t == RESP_TRADE) {
            trades_received++;
            printf("  <<< [TRADE EXECUTED] BuyID: %-5u | SellID: %-5u | Price: %-5u | Qty: %-5u | Latency: %u cyc (%.2f us)\n",
                   r.trade.buy_order_id, r.trade.sell_order_id,
                   r.trade.trade_price, r.trade.trade_qty,
                   r.trade.latency_cycles, r.trade.latency_cycles * 0.010);
            timeout_ms = 80; // Shorten timeout for subsequent back-to-back trades
        } else if (t == RESP_ERROR) {
            error_received = true;
            printf("  !!! [REJECTED] FPGA Returned Error: Code 0x%02X (%s) for Order ID: %u\n",
                   r.error.error_code, get_error_name(r.error.error_code), r.error.order_id);
            break;
        } else {
            break; // No more responses within timeout
        }
    }

    if (!error_received && trades_received == 0) {
        printf("  --- [RESTING] Order #%u rests in %s book. No eligible crossing counterparty.\n",
               id, (side == PKT_TYPE_BUY) ? "BUY " : "SELL");
    }

    // Synchronize local book tracking to mirror FPGA state
    uint8_t local_err = 0;
    process_order_in_book(side, id, price, qty, &local_err);

    // Query 7-segment trade value on board if a trade occurred
    if (trades_received > 0) {
        if (query_fpga_status(&sw, &stall, &book_rst, &last_val)) {
            printf("  [FPGA DISPLAY] Last Trade Value shown on 7-Segment LEDs: %u\n", last_val);
        }
    }

    g_last_order_end_us = get_time_us();
    display_order_book(NULL);
}

// -----------------------------------------------------------------------------
// Interactive Guided Entry Wizard
// -----------------------------------------------------------------------------
static void prompt_guided_order(void) {
    char buf[128];
    uint8_t side = PKT_TYPE_BUY;
    uint16_t id = g_next_auto_id;
    uint16_t price = 100;
    uint16_t qty = 10;

    printf("\n--- Guided Order Entry ---\n");

    // Side
    while (true) {
        printf("  Enter Side [B = Buy, S = Sell] (default: B): ");
        fflush(stdout);
        if (!fgets(buf, sizeof(buf), stdin)) return;
        char *p = buf; while (isspace((unsigned char)*p)) p++;
        if (*p == '\0' || *p == '\n' || *p == 'b' || *p == 'B') {
            side = PKT_TYPE_BUY;
            break;
        } else if (*p == 's' || *p == 'S') {
            side = PKT_TYPE_SELL;
            break;
        }
        printf("  Invalid side. Please enter 'B' for Buy or 'S' for Sell.\n");
    }

    // Order ID
    printf("  Enter Order ID [1..65535] (default: %u): ", g_next_auto_id);
    fflush(stdout);
    if (fgets(buf, sizeof(buf), stdin)) {
        char *p = buf; while (isspace((unsigned char)*p)) p++;
        if (*p != '\0' && *p != '\n') {
            int val = atoi(p);
            if (val > 0 && val <= 65535) id = (uint16_t)val;
        }
    }
    if (id >= g_next_auto_id) g_next_auto_id = id + 1;

    // Price
    while (true) {
        printf("  Enter Price [1..65535]: ");
        fflush(stdout);
        if (!fgets(buf, sizeof(buf), stdin)) return;
        int val = atoi(buf);
        if (val > 0 && val <= 65535) {
            price = (uint16_t)val;
            break;
        }
        printf("  Invalid price. Must be between 1 and 65535.\n");
    }

    // Quantity
    while (true) {
        printf("  Enter Quantity [1..65535]: ");
        fflush(stdout);
        if (!fgets(buf, sizeof(buf), stdin)) return;
        int val = atoi(buf);
        if (val > 0 && val <= 65535) {
            qty = (uint16_t)val;
            break;
        }
        printf("  Invalid quantity. Must be between 1 and 65535.\n");
    }

    submit_manual_order(side, id, price, qty);
}

// -----------------------------------------------------------------------------
// Interactive Reset Functionality
// -----------------------------------------------------------------------------
static void perform_reset(void) {
    printf("\n[RESET] Clearing order book...\n");
    if (!g_sim_mode) {
        // Clean hardware book by matching remaining orders or prompting btnC
        printf(">> Hint: You can press 'btnC' on the FPGA board to clear hardware books,\n");
        printf(">> or we can flush any resting orders. Clearing local book tracking...\n");
    }
    clear_local_book();
    display_order_book("ORDER BOOK CLEARED / RESET TO EMPTY");
}

// -----------------------------------------------------------------------------
// Status Query Display
// -----------------------------------------------------------------------------
static void print_status(void) {
    if (g_sim_mode) {
        printf("\n[STATUS] Running in simulation mode. No hardware board attached.\n");
        printf("         Order Book Occupancy: BUY = %d/16, SELL = %d/16\n\n", g_buy_count, g_sell_count);
        return;
    }
    uint16_t sw = 0;
    bool stall = false, book_rst = false;
    uint32_t last_val = 0;

    printf("\n[STATUS] Querying FPGA status telemetry over UART...\n");
    if (query_fpga_status(&sw, &stall, &book_rst, &last_val)) {
        printf("========================================================================================\n");
        printf("  FPGA HARDWARE TELEMETRY REPORT\n");
        printf("----------------------------------------------------------------------------------------\n");
        printf("  Slide Switches (SW15..SW0) : 0x%04X (Binary: ", sw);
        for (int b = 15; b >= 0; b--) {
            printf("%d", (sw >> b) & 1);
            if (b == 8) printf(" ");
        }
        printf(")\n");
        printf("  Stall State (SW15 / btnD)  : %s\n", stall ? "ACTIVE (Matching Halted)" : "OFF (Running)");
        printf("  Book Reset Sticky (btnC)   : %s\n", book_rst ? "PRESSED (Reset Triggered)" : "IDLE");
        printf("  7-Segment Trade Value BCD  : %u (Hex: 0x%08X)\n", last_val, last_val);
        printf("  Local Book Occupancy       : BUY = %d / 16, SELL = %d / 16\n", g_buy_count, g_sell_count);
        printf("========================================================================================\n\n");
    } else {
        printf("  [ERROR] No status telemetry response from FPGA. Check cable and power.\n\n");
    }
}

// -----------------------------------------------------------------------------
// Help Banner
// -----------------------------------------------------------------------------
static void print_help(void) {
    printf("\n========================================================================================\n");
    printf("  INTERACTIVE COMMAND & ORDER SYNTAX GUIDE\n");
    printf("----------------------------------------------------------------------------------------\n");
    printf("  1. Quick Order Entry:\n");
    printf("     BUY  <id> <price> <qty>    - Submit a BUY limit order\n");
    printf("     SELL <id> <price> <qty>    - Submit a SELL limit order\n");
    printf("     (Shorthand: 'B' or 'S' also accepted)\n");
    printf("     Examples:\n");
    printf("       BUY  101 100 10          (Buy order #101 @ price 100, qty 10)\n");
    printf("       SELL 102 100 10          (Sell order #102 @ price 100, qty 10 -> Crosses & Trades!)\n");
    printf("       B    103 105 20          (Buy order #103 @ price 105, qty 20)\n");
    printf("       S    104 100 5           (Sell order #104 @ price 100, qty 5  -> Partial Fill!)\n\n");
    printf("  2. Guided Step-by-Step Entry:\n");
    printf("     Type 'add', 'order', or 'new' to enter fields one at a time.\n\n");
    printf("  3. General Control Commands:\n");
    printf("     book     - View current order book state table (all resting bids & asks)\n");
    printf("     status   - Query FPGA hardware switches, stall state, and 7-seg trade value\n");
    printf("     stats    - Output system throughput report (Core TP_core and End-to-End TP_sys)\n");
    printf("     reset    - Clear the order book to an empty state\n");
    printf("     clear    - Clear the console screen\n");
    printf("     help     - Display this command reference\n");
    printf("     quit     - Exit interactive test session (or 'exit', 'q')\n");
    printf("========================================================================================\n\n");
}

// -----------------------------------------------------------------------------
// Interactive REPL Loop
// -----------------------------------------------------------------------------
int main(int argc, char **argv) {
    const char *port = "COM4";
    int baud = 115200;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--port") == 0 && i + 1 < argc) port = argv[++i];
        else if (strcmp(argv[i], "--baud") == 0 && i + 1 < argc) baud = atoi(argv[++i]);
        else if (strcmp(argv[i], "--sim") == 0 || strcmp(argv[i], "--selftest") == 0) g_sim_mode = true;
        else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
            printf("Usage: me_interactive [OPTIONS]\n");
            printf("Options:\n");
            printf("  --port <PORT>        Serial port (default: COM4)\n");
            printf("  --baud <RATE>        Baud rate (default: 115200)\n");
            printf("  --sim, --selftest    Run in software simulation mode without physical FPGA\n");
            printf("  --help               Show this message\n");
            return 0;
        }
    }

    printf("========================================================================================\n");
    printf("  FPGA ORDER MATCHING ENGINE — INTERACTIVE MANUAL TEST SUITE\n");
    printf("  Target: Digilent Nexys A7-100T (Artix-7) / Basys 3\n");
    printf("  Architecture: 4-Stage Pipelined Price-Time Priority Engine\n");
    printf("  Zero Hardcoded Orders: 100%% Driven by Terminal User Input\n");
    printf("========================================================================================\n\n");

    if (!g_sim_mode) {
        printf("[SERIAL] Opening port %s at %d baud...\n", port, baud);
        if (!serial_open(port, baud)) {
            fprintf(stderr, "Failed to open serial port %s.\n", port);
            fprintf(stderr, "Use --sim if you want to test in software simulation mode without hardware.\n");
            return 1;
        }
        printf("[SERIAL] Connected successfully!\n\n");
    } else {
        printf("[SIMULATION] Running in self-contained simulation mode.\n\n");
    }

    clear_local_book();
    display_order_book("INITIAL ORDER BOOK STATE (EMPTY)");
    print_help();

    char line[256];
    while (true) {
        printf("OrderEngine> ");
        fflush(stdout);

        if (!fgets(line, sizeof(line), stdin)) {
            break; // EOF or Ctrl+D
        }

        // Trim leading and trailing whitespace
        char *p = line;
        while (isspace((unsigned char)*p)) p++;
        char *end = p + strlen(p) - 1;
        while (end >= p && isspace((unsigned char)*end)) {
            *end = '\0';
            end--;
        }

        if (*p == '\0') continue;

        // Command parsing
        if (strcasecmp(p, "quit") == 0 || strcasecmp(p, "exit") == 0 || strcasecmp(p, "q") == 0) {
            if (g_session_orders_count > 0) {
                print_throughput_report();
            }
            printf("\nExiting interactive order matching session. Goodbye!\n");
            break;
        } else if (strcasecmp(p, "help") == 0 || strcasecmp(p, "?") == 0 || strcasecmp(p, "h") == 0) {
            print_help();
        } else if (strcasecmp(p, "stats") == 0 || strcasecmp(p, "tp") == 0 || strcasecmp(p, "throughput") == 0 || strcasecmp(p, "perf") == 0) {
            print_throughput_report();
        } else if (strcasecmp(p, "book") == 0 || strcasecmp(p, "bids") == 0 || strcasecmp(p, "asks") == 0) {
            display_order_book("CURRENT LIVE ORDER BOOK STATE");
        } else if (strcasecmp(p, "status") == 0 || strcasecmp(p, "stat") == 0) {
            print_status();
        } else if (strcasecmp(p, "reset") == 0 || strcasecmp(p, "rst") == 0) {
            perform_reset();
        } else if (strcasecmp(p, "clear") == 0 || strcasecmp(p, "cls") == 0) {
#ifdef _WIN32
            system("cls");
#else
            system("clear");
#endif
            display_order_book(NULL);
        } else if (strcasecmp(p, "add") == 0 || strcasecmp(p, "order") == 0 || strcasecmp(p, "new") == 0) {
            prompt_guided_order();
        } else {
            // Check for direct command format: <SIDE> <ID> <PRICE> <QTY>
            char side_str[32];
            int id = 0, price = 0, qty = 0;
            int tokens = sscanf(p, "%31s %d %d %d", side_str, &id, &price, &qty);

            if (tokens >= 1) {
                uint8_t side = 0;
                if (strcasecmp(side_str, "BUY") == 0 || strcasecmp(side_str, "B") == 0) {
                    side = PKT_TYPE_BUY;
                } else if (strcasecmp(side_str, "SELL") == 0 || strcasecmp(side_str, "S") == 0) {
                    side = PKT_TYPE_SELL;
                }

                if (side != 0) {
                    if (tokens == 4) {
                        // Full syntax: BUY <id> <price> <qty>
                        if (id <= 0 || id > 65535 || price <= 0 || price > 65535 || qty <= 0 || qty > 65535) {
                            printf("  [ERROR] Values out of range (1..65535). Please recheck ID, Price, and Quantity.\n");
                        } else {
                            if (id >= g_next_auto_id) g_next_auto_id = id + 1;
                            submit_manual_order(side, (uint16_t)id, (uint16_t)price, (uint16_t)qty);
                        }
                    } else if (tokens == 3) {
                        // Shorthand syntax without ID: BUY <price> <qty>
                        price = id; // First int was price
                        qty   = price; // Wait, tokens was 3: side, price, qty
                        int p_val = id;
                        int q_val = price; // Let's re-parse properly
                        if (sscanf(p, "%31s %d %d", side_str, &p_val, &q_val) == 3) {
                            uint16_t auto_id = g_next_auto_id++;
                            submit_manual_order(side, auto_id, (uint16_t)p_val, (uint16_t)q_val);
                        }
                    } else {
                        printf("  [ERROR] Incomplete order syntax.\n");
                        printf("  Format: BUY <id> <price> <qty>   (e.g., BUY 101 100 10)\n");
                        printf("  Or type 'add' for step-by-step guided input.\n");
                    }
                } else {
                    printf("  [UNKNOWN COMMAND] '%s'. Type 'help' for available commands.\n", p);
                }
            } else {
                printf("  [UNKNOWN COMMAND] '%s'. Type 'help' for available commands.\n", p);
            }
        }
    }

    if (!g_sim_mode) serial_close();
    return 0;
}
