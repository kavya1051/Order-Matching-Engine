// =============================================================================
// File        : me_host.c
// Project     : FPGA Order Matching Engine — Golden Reference Model & Host Client
// Purpose     : Single-file portable C99 program. Serves as:
//               1. Architectural Golden Reference Model with invariant self-checking.
//               2. Stimulus and expected-results hex vector generator for Verilog TBs.
//               3. Real-hardware serial test client (directed, randomized, stress, bench).
// Platforms   : Windows (Win32 COM API) & POSIX (termios / select)
// =============================================================================

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <time.h>

#ifdef _WIN32
  #include <windows.h>
#else
  #include <unistd.h>
  #include <fcntl.h>
  #include <termios.h>
  #include <sys/select.h>
  #include <errno.h>
#endif

// -----------------------------------------------------------------------------
// Protocol Constants
// -----------------------------------------------------------------------------
#define PKT_HEADER_RX        0xAA
#define PKT_HEADER_TRADE     0x55
#define PKT_HEADER_STATS     0x66
#define PKT_HEADER_STATS_EXT 0x67
#define PKT_HEADER_ERR       0xEE

#define PKT_TYPE_BUY         0x01
#define PKT_TYPE_SELL        0x02
#define PKT_TYPE_STATS_REQ   0x03
#define PKT_TYPE_BENCH_START 0x04

#define ERR_BAD_CHECKSUM     1
#define ERR_INVALID_TYPE     2
#define ERR_ZERO_PQ          3
#define ERR_TIMEOUT          4
#define ERR_FIFO_OVERFLOW    5
#define ERR_BOOK_FULL        6

#define DEFAULT_BOOK_DEPTH   16

// Global benchmark mode flag for verbose immediate serial packet logging
static bool g_bench_mode = false;

static const char* error_code_str(uint8_t code) {
    switch (code) {
        case ERR_BAD_CHECKSUM:  return "ERR_BAD_CHECKSUM (1)";
        case ERR_INVALID_TYPE:  return "ERR_INVALID_TYPE (2)";
        case ERR_ZERO_PQ:       return "ERR_ZERO_PRICE_OR_QTY (3)";
        case ERR_TIMEOUT:       return "ERR_TIMEOUT (4)";
        case ERR_FIFO_OVERFLOW: return "ERR_FIFO_OVERFLOW (5)";
        case ERR_BOOK_FULL:     return "ERR_BOOK_FULL (6)";
        default:                return "UNKNOWN_ERROR";
    }
}

// -----------------------------------------------------------------------------
// Data Structures
// -----------------------------------------------------------------------------
typedef struct {
    uint8_t  type;
    uint16_t order_id;
    uint16_t price;
    uint16_t qty;
    uint16_t timestamp;
} order_packet_t;

typedef struct {
    uint16_t buy_order_id;
    uint16_t sell_order_id;
    uint16_t trade_price;
    uint16_t trade_qty;
    uint32_t latency;
} trade_packet_t;

typedef struct {
    uint32_t orders_processed;
    uint32_t trades_executed;
    uint32_t active_cycles;
} stats_packet_t;

typedef struct {
    uint16_t min_latency;
    uint16_t max_latency;
    uint32_t sum_latency;
    uint16_t fifo_hwm;
    uint16_t overflow_count;
    uint16_t dropped_errors;
} stats_ext_packet_t;

typedef struct {
    uint8_t  err_code;
    uint16_t order_id;
} error_packet_t;

typedef enum {
    RESP_NONE = 0,
    RESP_TRADE,
    RESP_ERROR,
    RESP_STATS,
    RESP_STATS_EXT
} resp_type_t;

typedef struct {
    resp_type_t type;
    union {
        trade_packet_t     trade;
        error_packet_t     error;
        stats_packet_t     stats;
        stats_ext_packet_t stats_ext;
    };
} response_t;

// -----------------------------------------------------------------------------
// Golden Reference Model
// -----------------------------------------------------------------------------
typedef struct {
    bool     valid;
    uint16_t id;
    uint16_t price;
    uint16_t qty;
    uint32_t seq;
} ref_order_slot_t;

static int g_ref_depth = DEFAULT_BOOK_DEPTH;
static ref_order_slot_t *g_ref_buy = NULL;
static ref_order_slot_t *g_ref_sell = NULL;
static uint32_t g_ref_seq = 1;

static void ref_model_init(int depth) {
    g_ref_depth = depth;
    if (g_ref_buy) free(g_ref_buy);
    if (g_ref_sell) free(g_ref_sell);
    g_ref_buy = (ref_order_slot_t*)calloc(g_ref_depth, sizeof(ref_order_slot_t));
    g_ref_sell = (ref_order_slot_t*)calloc(g_ref_depth, sizeof(ref_order_slot_t));
    g_ref_seq = 1;
}

// Executes an order in the reference model. Returns number of trades generated.
static int ref_model_process_order(
    uint8_t side, uint16_t id, uint16_t price, uint16_t qty,
    trade_packet_t *trades_out, int max_trades,
    error_packet_t *err_out
) {
    if (err_out) err_out->err_code = 0;
    if (price == 0 || qty == 0) {
        if (err_out) {
            err_out->err_code = ERR_ZERO_PQ;
            err_out->order_id = id;
        }
        return 0;
    }

    int trade_count = 0;
    uint16_t rem_qty = qty;

    if (side == PKT_TYPE_BUY) {
        bool matching = true;
        while (matching && rem_qty > 0) {
            matching = false;
            int best_s = -1;
            uint16_t best_p = 0xFFFF;
            uint32_t best_seq = 0xFFFFFFFF;

            for (int s = 0; s < g_ref_depth; s++) {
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
                if (trades_out && trade_count < max_trades) {
                    trades_out[trade_count].buy_order_id  = id;
                    trades_out[trade_count].sell_order_id = g_ref_sell[best_s].id;
                    trades_out[trade_count].trade_price   = best_p;
                    trades_out[trade_count].trade_qty     = tr_qty;
                    trades_out[trade_count].latency       = 0;
                    trade_count++;
                }
                rem_qty -= tr_qty;
                g_ref_sell[best_s].qty -= tr_qty;
                if (g_ref_sell[best_s].qty == 0) {
                    g_ref_sell[best_s].valid = false;
                }
            }
        }

        if (rem_qty > 0) {
            int slot = -1;
            for (int s = 0; s < g_ref_depth; s++) {
                if (!g_ref_buy[s].valid) {
                    g_ref_buy[s].valid = true;
                    g_ref_buy[s].id    = id;
                    g_ref_buy[s].price = price;
                    g_ref_buy[s].qty   = rem_qty;
                    g_ref_buy[s].seq   = g_ref_seq++;
                    slot = s;
                    break;
                }
            }
            if (slot < 0) {
                // Book full: remainder dropped with error 6
                if (err_out) {
                    err_out->err_code = ERR_BOOK_FULL;
                    err_out->order_id = id;
                }
            }
        }
    } else {
        // SELL Side
        bool matching = true;
        while (matching && rem_qty > 0) {
            matching = false;
            int best_b = -1;
            uint16_t best_p = 0;
            uint32_t best_seq = 0xFFFFFFFF;

            for (int s = 0; s < g_ref_depth; s++) {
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
                if (trades_out && trade_count < max_trades) {
                    trades_out[trade_count].buy_order_id  = g_ref_buy[best_b].id;
                    trades_out[trade_count].sell_order_id = id;
                    trades_out[trade_count].trade_price   = best_p;
                    trades_out[trade_count].trade_qty     = tr_qty;
                    trades_out[trade_count].latency       = 0;
                    trade_count++;
                }
                rem_qty -= tr_qty;
                g_ref_buy[best_b].qty -= tr_qty;
                if (g_ref_buy[best_b].qty == 0) {
                    g_ref_buy[best_b].valid = false;
                }
            }
        }

        if (rem_qty > 0) {
            int slot = -1;
            for (int s = 0; s < g_ref_depth; s++) {
                if (!g_ref_sell[s].valid) {
                    g_ref_sell[s].valid = true;
                    g_ref_sell[s].id    = id;
                    g_ref_sell[s].price = price;
                    g_ref_sell[s].qty   = rem_qty;
                    g_ref_sell[s].seq   = g_ref_seq++;
                    slot = s;
                    break;
                }
            }
            if (slot < 0) {
                if (err_out) {
                    err_out->err_code = ERR_BOOK_FULL;
                    err_out->order_id = id;
                }
            }
        }
    }

    return trade_count;
}

// Invariant checker for reference model: book must never remain crossed
static bool ref_model_check_invariants(void) {
    uint16_t highest_bid = 0;
    uint16_t lowest_ask = 0xFFFF;

    for (int s = 0; s < g_ref_depth; s++) {
        if (g_ref_buy[s].valid && g_ref_buy[s].price > highest_bid) {
            highest_bid = g_ref_buy[s].price;
        }
        if (g_ref_sell[s].valid && g_ref_sell[s].price < lowest_ask) {
            lowest_ask = g_ref_sell[s].price;
        }
    }

    if (highest_bid > 0 && lowest_ask < 0xFFFF && highest_bid >= lowest_ask) {
        printf("INVARIANT VIOLATION: Crossed book detected! Bid=%u >= Ask=%u\n",
               highest_bid, lowest_ask);
        return false;
    }
    return true;
}

// -----------------------------------------------------------------------------
// Benchmark LFSR (Identical to bench_gen.v)
// -----------------------------------------------------------------------------
static uint16_t g_lfsr_state = 0xACE1;

static inline void lfsr_init(uint16_t seed) {
    g_lfsr_state = (seed == 0) ? 0xACE1 : seed;
}

static inline uint16_t lfsr_step(void) {
    uint16_t bit = ((g_lfsr_state >> 15) ^ (g_lfsr_state >> 13) ^
                    (g_lfsr_state >> 12) ^ (g_lfsr_state >> 10)) & 1;
    g_lfsr_state = (g_lfsr_state << 1) | bit;
    return g_lfsr_state;
}

// -----------------------------------------------------------------------------
// Packet Encoding / Decoding
// -----------------------------------------------------------------------------
static int encode_order_packet(const order_packet_t *ord, uint8_t *buf, int max_len) {
    if (max_len < 11) return -1;
    buf[0] = PKT_HEADER_RX;
    buf[1] = ord->type;
    buf[2] = (ord->order_id >> 8) & 0xFF;
    buf[3] = ord->order_id & 0xFF;
    buf[4] = (ord->price >> 8) & 0xFF;
    buf[5] = ord->price & 0xFF;
    buf[6] = (ord->qty >> 8) & 0xFF;
    buf[7] = ord->qty & 0xFF;
    buf[8] = (ord->timestamp >> 8) & 0xFF;
    buf[9] = ord->timestamp & 0xFF;

    uint8_t chk = 0;
    for (int i = 1; i <= 9; i++) chk ^= buf[i];
    buf[10] = chk;
    return 11;
}

// -----------------------------------------------------------------------------
// Platform Serial I/O
// -----------------------------------------------------------------------------
#ifdef _WIN32
static HANDLE g_hSerial = INVALID_HANDLE_VALUE;

static bool serial_open(const char *port, int baud) {
    char port_path[64];
    snprintf(port_path, sizeof(port_path), "\\\\.\\%s", port);
    g_hSerial = CreateFileA(port_path, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (g_hSerial == INVALID_HANDLE_VALUE) {
        fprintf(stderr, "Failed to open serial port %s (Error %lu)\n", port, GetLastError());
        return false;
    }

    DCB dcb = {0};
    dcb.DCBlength = sizeof(DCB);
    GetCommState(g_hSerial, &dcb);
    dcb.BaudRate = baud;
    dcb.ByteSize = 8;
    dcb.StopBits = ONESTOPBIT;
    dcb.Parity   = NOPARITY;
    dcb.fBinary  = TRUE;
    SetCommState(g_hSerial, &dcb);

    COMMTIMEOUTS timeouts = {0};
    timeouts.ReadIntervalTimeout = 2;
    timeouts.ReadTotalTimeoutConstant = 100;
    timeouts.ReadTotalTimeoutMultiplier = 0;
    timeouts.WriteTotalTimeoutConstant = 100;
    timeouts.WriteTotalTimeoutMultiplier = 0;
    SetCommTimeouts(g_hSerial, &timeouts);
    PurgeComm(g_hSerial, PURGE_RXCLEAR | PURGE_TXCLEAR);
    return true;
}

static void serial_close(void) {
    if (g_hSerial != INVALID_HANDLE_VALUE) {
        CloseHandle(g_hSerial);
        g_hSerial = INVALID_HANDLE_VALUE;
    }
}

static int serial_write(const uint8_t *buf, int len) {
    DWORD written = 0;
    WriteFile(g_hSerial, buf, len, &written, NULL);
    return (int)written;
}

static int serial_read(uint8_t *buf, int len) {
    DWORD nread = 0;
    ReadFile(g_hSerial, buf, len, &nread, NULL);
    return (int)nread;
}

static void serial_purge(void) {
    if (g_hSerial != INVALID_HANDLE_VALUE) {
        PurgeComm(g_hSerial, PURGE_RXCLEAR | PURGE_TXCLEAR);
    }
}
#else
static int g_fdSerial = -1;

static bool serial_open(const char *port, int baud) {
    g_fdSerial = open(port, O_RDWR | O_NOCTTY | O_NONBLOCK);
    if (g_fdSerial < 0) {
        fprintf(stderr, "Failed to open %s: %s\n", port, strerror(errno));
        return false;
    }
    struct termios tty;
    memset(&tty, 0, sizeof(tty));
    tcgetattr(g_fdSerial, &tty);
    speed_t spd = B115200;
    if (baud == 921600) spd = B921600;
    cfsetospeed(&tty, spd);
    cfsetispeed(&tty, spd);
    tty.c_cflag = (tty.c_cflag & ~CSIZE) | CS8 | CLOCAL | CREAD;
    tty.c_iflag = 0;
    tty.c_oflag = 0;
    tty.c_lflag = 0;
    tcsetattr(g_fdSerial, TCSANOW, &tty);
    tcflush(g_fdSerial, TCIOFLUSH);
    return true;
}

static void serial_close(void) {
    if (g_fdSerial >= 0) {
        close(g_fdSerial);
        g_fdSerial = -1;
    }
}

static int serial_write(const uint8_t *buf, int len) {
    return write(g_fdSerial, buf, len);
}

static int serial_read(uint8_t *buf, int len) {
    return read(g_fdSerial, buf, len);
}

static void serial_purge(void) {
    if (g_fdSerial >= 0) {
        tcflush(g_fdSerial, TCIOFLUSH);
    }
}
#endif

// Receives and parses one packet with timeout
static resp_type_t serial_recv_packet(response_t *resp, int timeout_ms) {
    uint8_t header = 0;
    int elapsed = 0;
    resp->type = RESP_NONE;

    // Scan for header
    while (elapsed < timeout_ms) {
        if (serial_read(&header, 1) == 1) {
            if (header == PKT_HEADER_TRADE || header == PKT_HEADER_ERR ||
                header == PKT_HEADER_STATS || header == PKT_HEADER_STATS_EXT) {
                break;
            } else if (g_bench_mode) {
                printf("[FPGA RAW BYTE] 0x%02X\n", header);
                fflush(stdout);
            }
        } else {
#ifdef _WIN32
            Sleep(1);
#else
            usleep(1000);
#endif
            elapsed++;
        }
    }

    if (elapsed >= timeout_ms) return RESP_NONE;

    if (header == PKT_HEADER_TRADE) {
        uint8_t payload[13];
        int got = 0;
        while (got < 13 && elapsed < timeout_ms) {
            int r = serial_read(payload + got, 13 - got);
            if (r > 0) got += r;
            else {
#ifdef _WIN32
                Sleep(1);
#else
                usleep(1000);
#endif
                elapsed++;
            }
        }
        if (got == 13) {
            resp->type = RESP_TRADE;
            resp->trade.buy_order_id  = (payload[0] << 8) | payload[1];
            resp->trade.sell_order_id = (payload[2] << 8) | payload[3];
            resp->trade.trade_price   = (payload[4] << 8) | payload[5];
            resp->trade.trade_qty     = (payload[6] << 8) | payload[7];
            resp->trade.latency       = ((uint32_t)payload[8] << 24) | ((uint32_t)payload[9] << 16) | ((uint32_t)payload[10] << 8) | payload[11];

            if (g_bench_mode) {
                printf("[FPGA TRADE PACKET (0x55)] BuyID: %u | SellID: %u | Price: %u | Qty: %u | HW Latency: %u cyc (%.2f us)\n",
                       resp->trade.buy_order_id, resp->trade.sell_order_id,
                       resp->trade.trade_price, resp->trade.trade_qty,
                       resp->trade.latency, resp->trade.latency * 0.01);
                fflush(stdout);
            }
            return RESP_TRADE;
        }
    } else if (header == PKT_HEADER_ERR) {
        uint8_t payload[4];
        int got = 0;
        while (got < 4 && elapsed < timeout_ms) {
            int r = serial_read(payload + got, 4 - got);
            if (r > 0) got += r;
            else {
#ifdef _WIN32
                Sleep(1);
#else
                usleep(1000);
#endif
                elapsed++;
            }
        }
        if (got == 4) {
            resp->type = RESP_ERROR;
            resp->error.err_code = payload[0];
            resp->error.order_id = (payload[1] << 8) | payload[2];

            if (g_bench_mode) {
                printf("[FPGA ERROR PACKET (0xEE)] Code: %d (%s) | Order ID: %u | Checksum: 0x%02X\n",
                       payload[0], error_code_str(payload[0]), resp->error.order_id, payload[3]);
                fflush(stdout);
            }
            return RESP_ERROR;
        }
    } else if (header == PKT_HEADER_STATS) {
        uint8_t payload[13];
        int got = 0;
        while (got < 13 && elapsed < timeout_ms) {
            int r = serial_read(payload + got, 13 - got);
            if (r > 0) got += r;
            else {
#ifdef _WIN32
                Sleep(1);
#else
                usleep(1000);
#endif
                elapsed++;
            }
        }
        if (got == 13) {
            resp->type = RESP_STATS;
            resp->stats.orders_processed = (payload[0] << 24) | (payload[1] << 16) | (payload[2] << 8) | payload[3];
            resp->stats.trades_executed  = (payload[4] << 24) | (payload[5] << 16) | (payload[6] << 8) | payload[7];
            resp->stats.active_cycles    = (payload[8] << 24) | (payload[9] << 16) | (payload[10] << 8) | payload[11];
            return RESP_STATS;
        }
    } else if (header == PKT_HEADER_STATS_EXT) {
        uint8_t payload[15];
        int got = 0;
        while (got < 15 && elapsed < timeout_ms) {
            int r = serial_read(payload + got, 15 - got);
            if (r > 0) got += r;
            else {
#ifdef _WIN32
                Sleep(1);
#else
                usleep(1000);
#endif
                elapsed++;
            }
        }
        if (got == 15) {
            resp->type = RESP_STATS_EXT;
            resp->stats_ext.min_latency    = (payload[0] << 8) | payload[1];
            resp->stats_ext.max_latency    = (payload[2] << 8) | payload[3];
            resp->stats_ext.sum_latency    = (payload[4] << 24) | (payload[5] << 16) | (payload[6] << 8) | payload[7];
            resp->stats_ext.fifo_hwm       = (payload[8] << 8) | payload[9];
            resp->stats_ext.overflow_count = (payload[10] << 8) | payload[11];
            resp->stats_ext.dropped_errors = (payload[12] << 8) | payload[13];
            return RESP_STATS_EXT;
        }
    }

    return RESP_NONE;
}

// -----------------------------------------------------------------------------
// Self-Test Mode (--selftest)
// -----------------------------------------------------------------------------
static int run_selftest(void) {
    printf("========================================================\n");
    printf("  RUNNING GOLDEN REFERENCE MODEL SELF-TEST\n");
    printf("========================================================\n");

    ref_model_init(DEFAULT_BOOK_DEPTH);
    trade_packet_t trades[16];
    error_packet_t err;
    int errors = 0;

    // Test 1: Empty book insert
    int n = ref_model_process_order(PKT_TYPE_SELL, 1, 100, 10, trades, 16, &err);
    if (n != 0 || !ref_model_check_invariants()) {
        printf("[FAIL] Test 1: Insert Sell #1 failed\n");
        errors++;
    } else {
        printf("[PASS] Test 1: Non-crossing SELL #1 inserted\n");
    }

    // Test 2: Crossing BUY with partial fill of resting SELL
    n = ref_model_process_order(PKT_TYPE_BUY, 2, 105, 4, trades, 16, &err);
    if (n != 1 || trades[0].buy_order_id != 2 || trades[0].sell_order_id != 1 ||
        trades[0].trade_price != 100 || trades[0].trade_qty != 4 || !ref_model_check_invariants()) {
        printf("[FAIL] Test 2: Partial trade match failed\n");
        errors++;
    } else {
        printf("[PASS] Test 2: Partial match executed at resting price 100\n");
    }

    // Test 3: Sweep across multiple price levels
    ref_model_init(DEFAULT_BOOK_DEPTH);
    ref_model_process_order(PKT_TYPE_SELL, 10, 95, 3, trades, 16, &err);
    ref_model_process_order(PKT_TYPE_SELL, 11, 98, 4, trades, 16, &err);
    n = ref_model_process_order(PKT_TYPE_BUY, 12, 100, 5, trades, 16, &err);
    if (n != 2 || trades[0].trade_price != 95 || trades[0].trade_qty != 3 ||
        trades[1].trade_price != 98 || trades[1].trade_qty != 2 || !ref_model_check_invariants()) {
        printf("[FAIL] Test 3: Multi-level sweep failed\n");
        errors++;
    } else {
        printf("[PASS] Test 3: Multi-level sweep executed in strict price priority\n");
    }

    // Test 4: Randomized stress on reference model (10,000 orders)
    printf("--- Running 10,000 random orders against reference model invariants ---\n");
    srand(0x12345678);
    for (int i = 1; i <= 10000; i++) {
        uint8_t side  = (rand() % 2 == 0) ? PKT_TYPE_BUY : PKT_TYPE_SELL;
        uint16_t price = 90 + (rand() % 25);
        uint16_t qty   = 1  + (rand() % 10);
        ref_model_process_order(side, (uint16_t)i, price, qty, trades, 16, &err);
        if (!ref_model_check_invariants()) {
            printf("[FAIL] Invariant failed at order #%d!\n", i);
            errors++;
            break;
        }
    }

    if (errors == 0) {
        printf("\n>>> PASS: Reference model passed all tests & invariants! <<<\n");
    } else {
        printf("\n>>> FAIL: Reference model encountered %d errors! <<<\n", errors);
    }
    return (errors == 0) ? 0 : 1;
}

// -----------------------------------------------------------------------------
// Vector Generation Mode (--gen-vectors)
// -----------------------------------------------------------------------------
static int run_gen_vectors(const char *dir, int num_orders, uint32_t seed) {
    char path_orders[256], path_trades[256], path_errors[256];
    snprintf(path_orders, sizeof(path_orders), "%s/orders.hex", dir);
    snprintf(path_trades, sizeof(path_trades), "%s/expected_trades.hex", dir);
    snprintf(path_errors, sizeof(path_errors), "%s/expected_errors.hex", dir);

    FILE *f_ord = fopen(path_orders, "w");
    FILE *f_trd = fopen(path_trades, "w");
    FILE *f_err = fopen(path_errors, "w");

    if (!f_ord || !f_trd || !f_err) {
        fprintf(stderr, "Failed to open vector files in %s\n", dir);
        return 1;
    }

    ref_model_init(DEFAULT_BOOK_DEPTH);
    srand(seed);

    printf("Generating %d orders vectors to %s (seed 0x%08X)...\n", num_orders, dir, seed);
    trade_packet_t tr_buf[32];
    error_packet_t err;

    for (int i = 1; i <= num_orders; i++) {
        uint8_t  side  = (rand() % 2 == 0) ? PKT_TYPE_BUY : PKT_TYPE_SELL;
        uint16_t id    = (uint16_t)i;
        uint16_t price = 90 + (rand() % 25);
        uint16_t qty   = 1  + (rand() % 10);
        uint16_t ts    = (uint16_t)(i & 0xFFFF);

        // Format for $readmemh: side_id_price_qty_ts (hex)
        fprintf(f_ord, "%02X_%04X_%04X_%04X_%04X\n", side, id, price, qty, ts);

        int num_trades = ref_model_process_order(side, id, price, qty, tr_buf, 32, &err);
        for (int t = 0; t < num_trades; t++) {
            // buy_id_sell_id_price_qty
            fprintf(f_trd, "%04X_%04X_%04X_%04X\n",
                    tr_buf[t].buy_order_id, tr_buf[t].sell_order_id,
                    tr_buf[t].trade_price, tr_buf[t].trade_qty);
        }

        if (err.err_code != 0) {
            fprintf(f_err, "%02X_%04X\n", err.err_code, err.order_id);
        }
    }

    fclose(f_ord);
    fclose(f_trd);
    fclose(f_err);
    printf("Vectors generated successfully.\n");
    return 0;
}

// -----------------------------------------------------------------------------
// On-Chip Benchmark Mode (--bench)
// -----------------------------------------------------------------------------
static int run_bench(const char *port, int baud, int n_orders, uint16_t seed, uint16_t span) {
    if (!serial_open(port, baud)) return 1;
    printf("Triggering on-chip hardware benchmark: N=%d seed=0x%04X span=%d\n",
           n_orders, seed, span);

    order_packet_t pkt;
    pkt.type      = PKT_TYPE_BENCH_START;
    pkt.order_id  = (uint16_t)n_orders;
    pkt.price     = seed;
    pkt.qty       = span;
    pkt.timestamp = 0;

    g_bench_mode = true;

    uint8_t raw[16];
    int len = encode_order_packet(&pkt, raw, sizeof(raw));
    serial_purge();
    serial_write(raw, len);

    printf("Waiting for benchmark completion and STATS packets...\n");
    response_t resp;
    resp_type_t t = RESP_NONE;
    int total_timeout_ms = 5000;
    clock_t start_tick = clock();

    while (1) {
        int elapsed_ms = (int)((clock() - start_tick) * 1000 / CLOCKS_PER_SEC);
        int remaining_ms = total_timeout_ms - elapsed_ms;
        if (remaining_ms <= 0) {
            printf("Timed out waiting for STATS from FPGA (no STATS packet within %d ms).\n", total_timeout_ms);
            break;
        }

        t = serial_recv_packet(&resp, remaining_ms);
        if (t == RESP_STATS) {
            break; // Found STATS!
        } else if (t == RESP_ERROR) {
            printf("--> Benchmark stopped: FPGA emitted ERROR code %d (%s) on Order ID %u.\n",
                   resp.error.err_code, error_code_str(resp.error.err_code), resp.error.order_id);
            break;
        } else if (t == RESP_TRADE) {
            // Trade printed immediately by serial_recv_packet(), continue waiting for STATS
            continue;
        } else if (t == RESP_NONE) {
            printf("Timed out waiting for STATS from FPGA.\n");
            break;
        }
    }

    if (t == RESP_STATS) {
        double active_us = (double)resp.stats.active_cycles * 0.010;
        printf("\n========================================================================================\n");
        printf("  SYSTEM THROUGHPUT & PERFORMANCE REPORT (Approach 1: Hardware Perf Counters)\n");
        printf("----------------------------------------------------------------------------------------\n");
        printf("  1. Pure Hardware Core Throughput (TP_core):\n");
        printf("     • Engine Clock Frequency      : 100.00 MHz (Clock Period = 10.00 ns)\n");
        printf("     • Orders Processed (N_orders) : %u orders\n", resp.stats.orders_processed);
        printf("     • Trades Executed (N_trades)  : %u trades\n", resp.stats.trades_executed);
        printf("     • Active Core Cycles (C_act)  : %u clock cycles (%.3f us active execution time)\n",
               resp.stats.active_cycles, active_us);

        if (resp.stats.active_cycles > 0 && resp.stats.orders_processed > 0) {
            double tp_core_mops = ((double)resp.stats.orders_processed / (double)resp.stats.active_cycles) * 100.0;
            double cyc_per_order = (double)resp.stats.active_cycles / (double)resp.stats.orders_processed;
            double trade_rate_mtrades = ((double)resp.stats.trades_executed / (double)resp.stats.active_cycles) * 100.0;
            printf("     • Core Processing Throughput  : %.3f MOPS (Million Orders/sec)  [%.1f cyc/order]\n",
                   tp_core_mops, cyc_per_order);
            printf("     • Core Trade Generation Rate  : %.3f MTrades/sec (Million Trades/sec)\n",
                   trade_rate_mtrades);
        } else {
            printf("     • Core Processing Throughput  : N/A (No active cycles recorded)\n");
        }

        printf("\n  2. End-to-End System Throughput (TP_sys):\n");
        printf("     • UART 115,200 Baud Limit     : 1047.27 Orders/sec (11 bytes/order line limit)\n");
        double core_rate = (resp.stats.active_cycles > 0 && resp.stats.orders_processed > 0) ? (((double)resp.stats.orders_processed / (double)resp.stats.active_cycles) * 100.0 * 1e6) : 0.0;
        if (core_rate > 0) {
            printf("     • Hardware Pipeline Advantage : %.1fx speedup over serial link\n", core_rate / 1047.27);
        }
        printf("========================================================================================\n\n");

        // Read chained STATS_EXT
        t = serial_recv_packet(&resp, 2000);
        if (t == RESP_STATS_EXT) {
            printf("\n--- EXTENDED LATENCY & FIFO METRICS ---\n");
            printf("  Min Latency      : %u cycles\n", resp.stats_ext.min_latency);
            printf("  Max Latency      : %u cycles\n", resp.stats_ext.max_latency);
            if (resp.stats.trades_executed > 0) {
                printf("  Avg Latency      : %.2f cycles\n",
                       (double)resp.stats_ext.sum_latency / resp.stats.trades_executed);
            }
            printf("  FIFO High Water  : %u entries\n", resp.stats_ext.fifo_hwm);
            printf("  FIFO Overflows   : %u\n", resp.stats_ext.overflow_count);
            printf("  Dropped Errors   : %u\n", resp.stats_ext.dropped_errors);
        }
    } else {
        printf("Timed out waiting for STATS from FPGA.\n");
    }

    serial_close();
    return 0;
}

// -----------------------------------------------------------------------------
// Main Entry
// -----------------------------------------------------------------------------
int main(int argc, char **argv) {
    if (argc < 2) {
        printf("Usage:\n");
        printf("  me_host --selftest\n");
        printf("  me_host --gen-vectors <dir> [--random N --seed S]\n");
        printf("  me_host --port <COMx|/dev/ttyUSBx> --baud <rate> --bench <N> --seed <S> --span <P>\n");
        return 1;
    }

    if (strcmp(argv[1], "--selftest") == 0) {
        return run_selftest();
    }

    if (strcmp(argv[1], "--gen-vectors") == 0) {
        const char *dir = (argc >= 3) ? argv[2] : "tb/vectors";
        int n = 100;
        uint32_t s = 0x12345678;
        for (int i = 3; i < argc; i++) {
            if (strcmp(argv[i], "--random") == 0 && i + 1 < argc) n = atoi(argv[++i]);
            if (strcmp(argv[i], "--seed") == 0 && i + 1 < argc) s = (uint32_t)strtoul(argv[++i], NULL, 0);
        }
        return run_gen_vectors(dir, n, s);
    }

    const char *port = "COM4";
    int baud = 115200;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--port") == 0 && i + 1 < argc) port = argv[++i];
        if (strcmp(argv[i], "--baud") == 0 && i + 1 < argc) baud = atoi(argv[++i]);
    }

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--bench") == 0 && i + 1 < argc) {
            int n = atoi(argv[++i]);
            uint16_t s = 0x1234;
            uint16_t span = 5;
            for (int j = i + 1; j < argc; j++) {
                if (strcmp(argv[j], "--seed") == 0 && j + 1 < argc) s = (uint16_t)strtoul(argv[++j], NULL, 0);
                if (strcmp(argv[j], "--span") == 0 && j + 1 < argc) span = (uint16_t)atoi(argv[++j]);
            }
            return run_bench(port, baud, n, s, span);
        }
    }

    return 0;
}
