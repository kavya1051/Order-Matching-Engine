# =============================================================================
# File        : scripts/run_all.ps1
# Project     : FPGA Order Matching Engine — Master Regression Test Suite
# Purpose     : Complete automated test runner for all unit testbenches,
#               top-level system testbench, golden reference model, and vectors.
# =============================================================================

$ErrorActionPreference = "Continue"

Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host "  FPGA ORDER MATCHING ENGINE — FULL REGRESSION TEST SUITE" -ForegroundColor Cyan
Write-Host "================================================================================" -ForegroundColor Cyan

$script:passCount = 0
$script:failCount = 0

# -----------------------------------------------------------------------------
# 1. Compile and Run Host Golden Reference Model Self-Test & Vector Generation
# -----------------------------------------------------------------------------
Write-Host "`n[1/4] Building and executing Host Golden Reference Model..." -ForegroundColor Yellow

gcc -Wall -Wextra -O2 host/me_host.c -o host/me_host.exe
if ($LASTEXITCODE -ne 0) {
    Write-Host '[FAIL] GCC compilation of host/me_host.c failed!' -ForegroundColor Red
    exit 1
}

.\host\me_host.exe --selftest
if ($LASTEXITCODE -eq 0) {
    Write-Host '[PASS] Golden Reference Model Invariant Checks (10,000 orders)' -ForegroundColor Green
    $script:passCount++
} else {
    Write-Host '[FAIL] Golden Reference Model Self-Test Failed!' -ForegroundColor Red
    $script:failCount++
}

if (!(Test-Path "tb/vectors")) {
    New-Item -ItemType Directory -Path "tb/vectors" | Out-Null
}

.\host\me_host.exe --gen-vectors tb/vectors --random 500 --seed 0x12345678
if ($LASTEXITCODE -eq 0) {
    Write-Host '[PASS] Vector Generation (500 orders -> tb/vectors/)' -ForegroundColor Green
    $script:passCount++
} else {
    Write-Host '[FAIL] Vector Generation Failed!' -ForegroundColor Red
    $script:failCount++
}

# -----------------------------------------------------------------------------
# Helper function to run a Verilog testbench in Vivado xsim
# -----------------------------------------------------------------------------
function Run-VivadoTB {
    param (
        [string]$Snapshot,
        [string]$TopTB,
        [string[]]$Sources
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    # 1. xvlog
    $xvlogArgs = @("-i", "rtl", "-i", "rtl/pipe") + $Sources
    $null = & xvlog.bat $xvlogArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] $TopTB (xvlog compilation error)" -ForegroundColor Red
        $script:failCount++
        return
    }

    # 2. xelab
    $null = & xelab.bat -timescale 1ns/1ps -top $TopTB -snapshot $Snapshot 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] $TopTB (xelab elaboration error)" -ForegroundColor Red
        $script:failCount++
        return
    }

    # 3. xsim
    $simOut = & xsim.bat $Snapshot -R 2>&1
    $sw.Stop()
    $elapsedSec = [math]::Round($sw.Elapsed.TotalSeconds, 2)

    # Check for actual failure markers in output
    $hasFailure = $false
    foreach ($line in $simOut) {
        if ($line -match "\[FAIL\]" -or $line -match "^FAIL:" -or $line -match "MISMATCH at" -or $line -match "ERROR:") {
            $hasFailure = $true
            break
        }
    }

    if ($hasFailure) {
        Write-Host "[FAIL] $TopTB ($elapsedSec s)" -ForegroundColor Red
        $simOut | Where-Object { $_ -match "\[FAIL\]|^FAIL:|MISMATCH|ERROR:" } | ForEach-Object { Write-Host "       $_" -ForegroundColor DarkRed }
        $script:failCount++
    } else {
        Write-Host "[PASS] $TopTB ($elapsedSec s)" -ForegroundColor Green
        $script:passCount++
    }
}

# -----------------------------------------------------------------------------
# 2. Sequential & Baseline Unit Testbenches
# -----------------------------------------------------------------------------
Write-Host "`n[2/4] Running Vivado Simulator Unit Testbenches..." -ForegroundColor Yellow

Run-VivadoTB "tb_reset_sync" "reset_sync_tb" @("tb/unit/reset_sync_tb.v", "rtl/reset_sync.v")
Run-VivadoTB "tb_uart_loop" "uart_loopback_tb" @("tb/unit/uart_loopback_tb.v", "rtl/uart_rx.v", "rtl/uart_tx.v")
Run-VivadoTB "tb_sync_fifo" "sync_fifo_tb" @("tb/unit/sync_fifo_tb.v", "rtl/sync_fifo.v")
Run-VivadoTB "tb_order_book" "order_book_tb" @("tb/unit/order_book_tb.v", "rtl/order_book.v")
Run-VivadoTB "tb_exec_commit" "exec_commit_tb" @("tb/unit/exec_commit_tb.v", "rtl/exec_commit.v")
Run-VivadoTB "tb_matcher_seq" "matcher_seq_tb" @("tb/unit/matcher_seq_tb.v", "rtl/matcher_seq.v", "rtl/order_book.v", "rtl/exec_commit.v")
Run-VivadoTB "tb_engine_seq" "engine_seq_tb" @("tb/unit/engine_seq_tb.v", "rtl/engine_seq.v", "rtl/matcher_seq.v", "rtl/order_book.v", "rtl/exec_commit.v")

# Pipelined Unit Testbenches
Run-VivadoTB "tb_book_sorted" "book_side_sorted_tb" @("tb/unit/book_side_sorted_tb.v", "rtl/pipe/book_side_sorted.v")
Run-VivadoTB "tb_match_pipe" "match_pipe_tb" @("tb/unit/match_pipe_tb.v", "rtl/pipe/match_pipe.v", "rtl/pipe/book_side_sorted.v")
Run-VivadoTB "tb_engine_pipe" "engine_pipe_tb" @("tb/unit/engine_pipe_tb.v", "rtl/pipe/engine_pipe.v", "rtl/pipe/match_pipe.v", "rtl/pipe/book_side_sorted.v", "rtl/sync_fifo.v")
Run-VivadoTB "tb_engine_equiv" "engine_equiv_tb" @("tb/unit/engine_equiv_tb.v", "rtl/sync_fifo.v", "rtl/order_book.v", "rtl/exec_commit.v", "rtl/matcher_seq.v", "rtl/engine_seq.v", "rtl/pipe/book_side_sorted.v", "rtl/pipe/match_pipe.v", "rtl/pipe/engine_pipe.v")
Run-VivadoTB "tb_bench_gen" "bench_gen_tb" @("tb/unit/bench_gen_tb.v", "rtl/pipe/bench_gen.v")

# Peripheral & Top-Level Blocks
Run-VivadoTB "tb_order_parser" "order_parser_tb" @("tb/unit/order_parser_tb.v", "rtl/order_parser.v")
Run-VivadoTB "tb_perf_counters" "perf_counters_tb" @("tb/unit/perf_counters_tb.v", "rtl/perf_counters.v")
Run-VivadoTB "tb_trade_output" "trade_output_tb" @("tb/unit/trade_output_tb.v", "rtl/trade_output.v", "rtl/sync_fifo.v")

# -----------------------------------------------------------------------------
# 3. System Testbenches
# -----------------------------------------------------------------------------
Write-Host "`n[3/4] Running Vivado Simulator Top-Level System Testbenches..." -ForegroundColor Yellow

$topSrcs = @(
    "rtl/reset_sync.v", "rtl/uart_rx.v", "rtl/uart_tx.v", "rtl/order_parser.v",
    "rtl/sync_fifo.v", "rtl/order_book.v", "rtl/matcher_seq.v", "rtl/exec_commit.v",
    "rtl/engine_seq.v", "rtl/pipe/book_side_sorted.v", "rtl/pipe/match_pipe.v",
    "rtl/pipe/engine_pipe.v", "rtl/pipe/bench_gen.v", "rtl/perf_counters.v",
    "rtl/trade_output.v", "rtl/fpga_top.v"
)

Run-VivadoTB "tb_fpga_top" "fpga_top_tb" (@("tb/fpga_top_tb.v") + $topSrcs)
Run-VivadoTB "tb_fpga_top_system" "fpga_top_system_tb" (@("tb/system/fpga_top_system_tb.v") + $topSrcs)

# -----------------------------------------------------------------------------
# 4. Summary
# -----------------------------------------------------------------------------
Write-Host "`n================================================================================" -ForegroundColor Cyan
if ($script:failCount -eq 0) {
    Write-Host "  REGRESSION SUMMARY: $script:passCount PASSED, $script:failCount FAILED" -ForegroundColor Green
} else {
    Write-Host "  REGRESSION SUMMARY: $script:passCount PASSED, $script:failCount FAILED" -ForegroundColor Red
}
Write-Host "================================================================================" -ForegroundColor Cyan

if ($script:failCount -ne 0) {
    exit 1
}
exit 0
