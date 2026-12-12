#!/usr/bin/env python3
# =============================================================================
# File        : scripts/run_all.py
# Project     : FPGA Order Matching Engine — Master Regression Test Suite
# Purpose     : Automated execution of golden reference model self-test,
#               vector generation, all unit testbenches, and top-level system TB.
# =============================================================================

import os
import sys
import time
import subprocess

PASS_COUNT = 0
FAIL_COUNT = 0
TEST_RESULTS = []

def run_cmd(cmd, desc=""):
    global PASS_COUNT, FAIL_COUNT
    t0 = time.time()
    res = subprocess.run(cmd, shell=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    dt = time.time() - t0
    return res.returncode, res.stdout, dt

def record_result(name, passed, elapsed, note=""):
    global PASS_COUNT, FAIL_COUNT
    if passed:
        PASS_COUNT += 1
        print(f"  \033[92m[PASS]\033[0m {name:<26} ({elapsed:5.2f}s) {note}", flush=True)
        TEST_RESULTS.append((name, "PASS", f"{elapsed:.2f}s", note))
    else:
        FAIL_COUNT += 1
        print(f"  \033[91m[FAIL]\033[0m {name:<26} ({elapsed:5.2f}s) {note}", flush=True)
        TEST_RESULTS.append((name, "FAIL", f"{elapsed:.2f}s", note))

def run_vivado_tb(snapshot, top_tb, sources):
    t0 = time.time()
    src_str = " ".join([f'"{s}"' for s in sources])
    
    # 1. xvlog
    xvlog_cmd = f'xvlog -i "rtl" -i "rtl/pipe" {src_str}'
    rc, out, _ = run_cmd(xvlog_cmd)
    if rc != 0:
        record_result(top_tb, False, time.time() - t0, "xvlog compilation error")
        return False

    # 2. xelab
    xelab_cmd = f'xelab -timescale 1ns/1ps -top {top_tb} -snapshot {snapshot}'
    rc, out, _ = run_cmd(xelab_cmd)
    if rc != 0:
        record_result(top_tb, False, time.time() - t0, "xelab elaboration error")
        return False

    # 3. xsim
    xsim_cmd = f'xsim {snapshot} -R'
    rc, out, dt = run_cmd(xsim_cmd)
    
    # Detect failure markers in simulation output
    failed = False
    fail_reasons = []
    for line in out.splitlines():
        if any(marker in line for marker in ["[FAIL]", "FAIL:", "MISMATCH at", "ERROR:"]):
            failed = True
            fail_reasons.append(line.strip())

    total_time = time.time() - t0
    if failed:
        record_result(top_tb, False, total_time, " | ".join(fail_reasons[:2]))
        return False
    else:
        record_result(top_tb, True, total_time, "All assertions passed")
        return True

def main():
    print("=" * 80)
    print("  FPGA ORDER MATCHING ENGINE — FULL REGRESSION TEST SUITE")
    print("=" * 80)

    # 1. Build and Run Golden Reference Model
    print("\n[1/4] Building and executing Host Golden Reference Model...")
    rc, out, dt = run_cmd("gcc -Wall -Wextra -O2 host/me_host.c -o host/me_host.exe")
    if rc != 0:
        print("[FAIL] Compilation of host/me_host.c failed:\n", out)
        sys.exit(1)

    rc, out, dt = run_cmd("host\\me_host.exe --selftest")
    record_result("ref_model_selftest", rc == 0, dt, "10,000 random order invariant checks")

    os.makedirs("tb/vectors", exist_ok=True)
    rc, out, dt = run_cmd("host\\me_host.exe --gen-vectors tb/vectors --random 500 --seed 0x12345678")
    record_result("vector_generation", rc == 0, dt, "500 orders -> tb/vectors/")

    # 2. Unit Testbenches
    print("\n[2/4] Running Vivado Simulator Unit Testbenches...")
    
    # Sequential & Baseline Modules
    run_vivado_tb("tb_reset_sync", "reset_sync_tb", ["tb/unit/reset_sync_tb.v", "rtl/reset_sync.v"])
    run_vivado_tb("tb_uart_loop", "uart_loopback_tb", ["tb/unit/uart_loopback_tb.v", "rtl/uart_rx.v", "rtl/uart_tx.v"])
    run_vivado_tb("tb_sync_fifo", "sync_fifo_tb", ["tb/unit/sync_fifo_tb.v", "rtl/sync_fifo.v"])
    run_vivado_tb("tb_order_book", "order_book_tb", ["tb/unit/order_book_tb.v", "rtl/order_book.v"])
    run_vivado_tb("tb_exec_commit", "exec_commit_tb", ["tb/unit/exec_commit_tb.v", "rtl/exec_commit.v"])
    run_vivado_tb("tb_matcher_seq", "matcher_seq_tb", ["tb/unit/matcher_seq_tb.v", "rtl/matcher_seq.v", "rtl/order_book.v", "rtl/exec_commit.v"])
    run_vivado_tb("tb_engine_seq", "engine_seq_tb", ["tb/unit/engine_seq_tb.v", "rtl/engine_seq.v", "rtl/matcher_seq.v", "rtl/order_book.v", "rtl/exec_commit.v"])

    # Pipelined Modules
    run_vivado_tb("tb_book_sorted", "book_side_sorted_tb", ["tb/unit/book_side_sorted_tb.v", "rtl/pipe/book_side_sorted.v"])
    run_vivado_tb("tb_match_pipe", "match_pipe_tb", ["tb/unit/match_pipe_tb.v", "rtl/pipe/match_pipe.v", "rtl/pipe/book_side_sorted.v"])
    run_vivado_tb("tb_engine_pipe", "engine_pipe_tb", ["tb/unit/engine_pipe_tb.v", "rtl/pipe/engine_pipe.v", "rtl/pipe/match_pipe.v", "rtl/pipe/book_side_sorted.v", "rtl/sync_fifo.v"])
    run_vivado_tb("tb_engine_equiv", "engine_equiv_tb", ["tb/unit/engine_equiv_tb.v", "rtl/sync_fifo.v", "rtl/order_book.v", "rtl/exec_commit.v", "rtl/matcher_seq.v", "rtl/engine_seq.v", "rtl/pipe/book_side_sorted.v", "rtl/pipe/match_pipe.v", "rtl/pipe/engine_pipe.v"])
    run_vivado_tb("tb_bench_gen", "bench_gen_tb", ["tb/unit/bench_gen_tb.v", "rtl/pipe/bench_gen.v"])

    # Peripherals & Top-Level Blocks
    run_vivado_tb("tb_order_parser", "order_parser_tb", ["tb/unit/order_parser_tb.v", "rtl/order_parser.v"])
    run_vivado_tb("tb_perf_counters", "perf_counters_tb", ["tb/unit/perf_counters_tb.v", "rtl/perf_counters.v"])
    run_vivado_tb("tb_trade_output", "trade_output_tb", ["tb/unit/trade_output_tb.v", "rtl/trade_output.v", "rtl/sync_fifo.v"])

    # 3. System Testbenches
    print("\n[3/4] Running Vivado Simulator Top-Level System Testbenches...")
    top_srcs = [
        "rtl/reset_sync.v", "rtl/uart_rx.v", "rtl/uart_tx.v", "rtl/order_parser.v",
        "rtl/sync_fifo.v", "rtl/order_book.v", "rtl/matcher_seq.v", "rtl/exec_commit.v",
        "rtl/engine_seq.v", "rtl/pipe/book_side_sorted.v", "rtl/pipe/match_pipe.v",
        "rtl/pipe/engine_pipe.v", "rtl/pipe/bench_gen.v", "rtl/perf_counters.v",
        "rtl/trade_output.v", "rtl/fpga_top.v"
    ]
    run_vivado_tb("tb_fpga_top", "fpga_top_tb", ["tb/fpga_top_tb.v"] + top_srcs)
    run_vivado_tb("tb_fpga_top_system", "fpga_top_system_tb", ["tb/system/fpga_top_system_tb.v"] + top_srcs)

    # 4. Summary Table
    print("\n" + "=" * 80)
    print(f"  REGRESSION SUMMARY: {PASS_COUNT} PASSED, {FAIL_COUNT} FAILED (Total: {PASS_COUNT + FAIL_COUNT})")
    print("=" * 80)
    
    if FAIL_COUNT != 0:
        sys.exit(1)
    else:
        print("  \033[92mALL TESTS PASSED SUCCESSFULLY!\033[0m")
        sys.exit(0)

if __name__ == "__main__":
    main()
