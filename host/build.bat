@echo off
echo Compiling FPGA Trade Client...
gcc -O2 -Wall "%~dp0trade_client.c" -o "%~dp0trade_client.exe"
if %ERRORLEVEL% EQU 0 (
    echo [SUCCESS] trade_client.exe built successfully.
) else (
    echo [ERROR] Compilation failed with error code %ERRORLEVEL%.
)
