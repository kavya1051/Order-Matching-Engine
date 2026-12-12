/**
 * @file me_protocol.h
 * @brief Binary packet protocol definitions for FPGA Order Matching Engine.
 * 
 * Target Board: Digilent Nexys A7-100T (Artix-7 XC7A100T)
 * UART Configuration: 115200 Baud, 8 Data Bits, 1 Stop Bit, No Parity (8N1)
 *
 * Matching RTL definitions: rtl/me_defs.vh
 */

#ifndef ME_PROTOCOL_H
#define ME_PROTOCOL_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---------------------------------------------------------------------------
// Packet Header Bytes
// ---------------------------------------------------------------------------
#define PKT_HEADER_IN     0xAA  ///< Host -> FPGA packet marker
#define PKT_HEADER_TRADE  0x55  ///< FPGA -> Host executed trade
#define PKT_HEADER_STATS  0x66  ///< FPGA -> Host statistics snapshot
#define PKT_HEADER_STATUS 0x77  ///< FPGA -> Host switch & system status
#define PKT_HEADER_ERROR  0xEE  ///< FPGA -> Host error indicator

// ---------------------------------------------------------------------------
// Packet Type Codes (Host -> FPGA)
// ---------------------------------------------------------------------------
#define PKT_TYPE_BUY        0x01
#define PKT_TYPE_SELL       0x02
#define PKT_TYPE_STATS_REQ  0x03
#define PKT_TYPE_STATUS_REQ 0x05

// ---------------------------------------------------------------------------
// Error Codes (FPGA -> Host)
// ---------------------------------------------------------------------------
#define ERR_CODE_BAD_CHECKSUM   1  ///< XOR checksum mismatch
#define ERR_CODE_INVALID_TYPE   2  ///< Unknown packet type
#define ERR_CODE_ZERO_PQ        3  ///< Zero price or zero quantity
#define ERR_CODE_TIMEOUT        4  ///< Inter-byte timeout (> 1 ms without next byte)
#define ERR_CODE_FIFO_OVERFLOW  5  ///< Input FIFO full; order dropped
#define ERR_CODE_BOOK_FULL      6  ///< Order book capacity exceeded; remainder dropped

// ---------------------------------------------------------------------------
// Packet Sizes (in bytes)
// ---------------------------------------------------------------------------
#define PKT_SIZE_HOST_IN   11
#define PKT_SIZE_FPGA_TRADE 14
#define PKT_SIZE_FPGA_STATS 14
#define PKT_SIZE_FPGA_STATUS 10
#define PKT_SIZE_FPGA_ERROR  5

// ---------------------------------------------------------------------------
// Endianness Helpers (Big-Endian network byte order for UART)
// ---------------------------------------------------------------------------
static inline uint16_t me_htons(uint16_t v) {
    return (uint16_t)((v << 8) | (v >> 8));
}

static inline uint16_t me_ntohs(uint16_t v) {
    return me_htons(v);
}

static inline uint32_t me_htonl(uint32_t v) {
    return ((v >> 24) & 0x000000FF) |
           ((v >> 8)  & 0x0000FF00) |
           ((v << 8)  & 0x00FF0000) |
           ((v << 24) & 0xFF000000);
}

static inline uint32_t me_ntohl(uint32_t v) {
    return me_htonl(v);
}

// ---------------------------------------------------------------------------
// Checksum Calculation (XOR of specified range)
// ---------------------------------------------------------------------------
static inline uint8_t me_calc_checksum(const uint8_t *data, size_t len) {
    uint8_t c = 0;
    for (size_t i = 0; i < len; i++) {
        c ^= data[i];
    }
    return c;
}

// ---------------------------------------------------------------------------
// Packet Data Structures (1-byte packed)
// ---------------------------------------------------------------------------
#pragma pack(push, 1)

/**
 * @brief Host -> FPGA Order / Stats-Request Packet (11 bytes)
 */
typedef struct {
    uint8_t  header;       ///< Must be 0xAA
    uint8_t  type;         ///< 0x01 = BUY, 0x02 = SELL, 0x03 = STATS_REQ
    uint16_t order_id;     ///< Big-endian 16-bit Order ID
    uint16_t price;        ///< Big-endian 16-bit price in unsigned ticks
    uint16_t quantity;     ///< Big-endian 16-bit quantity
    uint16_t timestamp;    ///< Big-endian 16-bit host timestamp
    uint8_t  checksum;     ///< XOR of bytes 1..9
} pkt_host_order_t;

/**
 * @brief FPGA -> Host Executed Trade Packet (14 bytes)
 */
typedef struct {
    uint8_t  header;          ///< Must be 0x55
    uint16_t buy_order_id;    ///< Big-endian 16-bit Buyer Order ID
    uint16_t sell_order_id;   ///< Big-endian 16-bit Seller Order ID
    uint16_t trade_price;     ///< Big-endian 16-bit executed trade price
    uint16_t trade_qty;       ///< Big-endian 16-bit executed quantity
    uint32_t latency_cycles;  ///< Big-endian 32-bit hardware cycle latency (100 MHz clock cycles)
    uint8_t  checksum;        ///< XOR of bytes 1..12
} pkt_fpga_trade_t;

/**
 * @brief FPGA -> Host Performance Statistics Packet (14 bytes)
 */
typedef struct {
    uint8_t  header;            ///< Must be 0x66
    uint32_t orders_processed;  ///< Big-endian 32-bit total orders processed
    uint32_t trades_executed;   ///< Big-endian 32-bit total trades executed
    uint32_t active_cycles;     ///< Big-endian 32-bit engine active clock cycles
    uint8_t  checksum;          ///< XOR of bytes 1..12
} pkt_fpga_stats_t;

/**
 * @brief FPGA -> Host Switch and System Status Packet (10 bytes)
 */
typedef struct {
    uint8_t  header;            ///< Must be 0x77
    uint16_t switches;          ///< Big-endian 16-bit switch state sw[15:0]
    uint8_t  stall_active;      ///< 1 = engine stalled
    uint8_t  book_rst_active;   ///< 1 = book reset triggered
    uint32_t last_trade_val;    ///< Big-endian 32-bit trade value
    uint8_t  checksum;          ///< XOR of bytes 1..8
} pkt_fpga_status_t;

/**
 * @brief FPGA -> Host Error Packet (5 bytes)
 */
typedef struct {
    uint8_t  header;       ///< Must be 0xEE
    uint8_t  error_code;   ///< 1=Bad Checksum, 2=Type, 3=ZeroPQ, 4=Timeout, 5=FIFO, 6=Book
    uint16_t order_id;     ///< Big-endian 16-bit Order ID associated with error (or 0)
    uint8_t  checksum;     ///< XOR of bytes 1..3
} pkt_fpga_error_t;

#pragma pack(pop)

/**
 * @brief Returns human-readable error description string.
 */
static inline const char *me_error_str(uint8_t code) {
    switch (code) {
        case ERR_CODE_BAD_CHECKSUM:  return "BAD_CHECKSUM (XOR Mismatch)";
        case ERR_CODE_INVALID_TYPE:  return "INVALID_TYPE (Expected 0x01, 0x02, or 0x03)";
        case ERR_CODE_ZERO_PQ:       return "ZERO_PRICE_OR_QTY (Price or Qty was 0)";
        case ERR_CODE_TIMEOUT:       return "INTER_BYTE_TIMEOUT (> 1 ms inter-byte delay)";
        case ERR_CODE_FIFO_OVERFLOW: return "FIFO_OVERFLOW (Input FIFO capacity exceeded)";
        case ERR_CODE_BOOK_FULL:     return "ORDER_BOOK_FULL (Book capacity 16 slots full)";
        default:                     return "UNKNOWN_ERROR";
    }
}

#ifdef __cplusplus
}
#endif

#endif // ME_PROTOCOL_H
