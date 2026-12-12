import sys

def update_file(filepath, replacements):
    with open(filepath, 'r', encoding='utf-8') as f:
        content = f.read()
    
    for target, repl in replacements:
        if target not in content:
            print(f"Error: Target not found in {filepath}:\n{target[:60]}")
            sys.exit(1)
        content = content.replace(target, repl, 1)
        print(f"Replaced target in {filepath}")
    
    with open(filepath, 'w', encoding='utf-8') as f:
        f.write(content)

# 2. me_interactive.c
inter_reps = [
    ('uint16_t latency;\n} trade_event_t;',
     'uint32_t latency;\n} trade_event_t;'),
]
update_file('host/me_interactive.c', inter_reps)

# 3. me_reset_test.c
reset_reps = [
    ('uint8_t c = me_calc_checksum((uint8_t *)&out->trade + 1, 10);',
     'uint8_t c = me_calc_checksum((uint8_t *)&out->trade + 1, 12);'),

    ('out->trade.latency_cycles = me_ntohs(out->trade.latency_cycles);',
     'out->trade.latency_cycles = me_ntohl(out->trade.latency_cycles);'),
]
update_file('host/me_reset_test.c', reset_reps)

# 4. me_host.c
host_reps = [
    ('uint16_t latency;\n} trade_packet_t;',
     'uint32_t latency;\n} trade_packet_t;'),

    ('uint8_t payload[11];\n        int got = 0;\n        while (got < 11 && elapsed < timeout_ms) {\n            int r = serial_read(payload + got, 11 - got);',
     'uint8_t payload[13];\n        int got = 0;\n        while (got < 13 && elapsed < timeout_ms) {\n            int r = serial_read(payload + got, 13 - got);'),

    ('if (got == 11) {\n            resp->type = RESP_TRADE;\n            resp->trade.buy_order_id  = (payload[0] << 8) | payload[1];\n            resp->trade.sell_order_id = (payload[2] << 8) | payload[3];\n            resp->trade.trade_price   = (payload[4] << 8) | payload[5];\n            resp->trade.trade_qty     = (payload[6] << 8) | payload[7];\n            resp->trade.latency       = (payload[8] << 8) | payload[9];',
     'if (got == 13) {\n            resp->type = RESP_TRADE;\n            resp->trade.buy_order_id  = (payload[0] << 8) | payload[1];\n            resp->trade.sell_order_id = (payload[2] << 8) | payload[3];\n            resp->trade.trade_price   = (payload[4] << 8) | payload[5];\n            resp->trade.trade_qty     = (payload[6] << 8) | payload[7];\n            resp->trade.latency       = ((uint32_t)payload[8] << 24) | ((uint32_t)payload[9] << 16) | ((uint32_t)payload[10] << 8) | payload[11];'),
]
update_file('host/me_host.c', host_reps)

# 5. trade_client.c
tc_reps = [
    ('uint8_t exp_chk = me_calc_checksum((uint8_t *)&out_pkt->trade + 1, 10);',
     'uint8_t exp_chk = me_calc_checksum((uint8_t *)&out_pkt->trade + 1, 12);'),

    ('out_pkt->trade.latency_cycles = me_ntohs(out_pkt->trade.latency_cycles);',
     'out_pkt->trade.latency_cycles = me_ntohl(out_pkt->trade.latency_cycles);'),
]
update_file('host/trade_client.c', tc_reps)

print("All remaining files updated successfully!")
