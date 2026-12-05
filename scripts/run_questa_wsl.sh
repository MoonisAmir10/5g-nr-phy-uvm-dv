#!/usr/bin/env bash
# ==============================================================================
# WSL -> Windows QuestaSim 2024.1 Batch Bridge
#
# Stages rtl/, cmodel/, tb/, and sim/ onto fast local Windows NTFS
# (D:\questa_work\nr_phy_dv) to avoid slow \\wsl.localhost 9P I/O,
# optionally compiles a 64-bit C++17 DPI-C DLL via MinGW-W64 g++.exe,
# runs QuestaSim 2024.1 in batch mode (-c < /dev/null), syncs reports and
# UCDB back into build/questa/<run_name>/, and validates logs for UVM/compile
# errors.
# ==============================================================================
set -euo pipefail

RUN_NAME="default"
DO_SCRIPT=""
DPI_LIB=""
DPI_SRCS=()
VSIM_EXTRA=""
UVM_TEST="nr_directed_phy_test"
SV_SEED="101"
VLOG_EXTRA=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --run-name)
            RUN_NAME="$2"
            shift 2
            ;;
        --do)
            DO_SCRIPT="$2"
            shift 2
            ;;
        --dpi-lib)
            DPI_LIB="$2"
            shift 2
            ;;
        --dpi-src)
            shift
            while [[ $# -gt 0 && "$1" != --* ]]; do
                DPI_SRCS+=("$1")
                shift
            done
            ;;
        --vsim-args)
            VSIM_EXTRA="$2"
            shift 2
            ;;
        --vlog-args)
            VLOG_EXTRA="$2"
            shift 2
            ;;
        --test)
            UVM_TEST="$2"
            shift 2
            ;;
        --seed)
            SV_SEED="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 --run-name <tag> --do <sim/script.do> [--dpi-lib <name> --dpi-src <cpp ...>] [--vsim-args \"...\"]"
            exit 0
            ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

if [[ -z "$DO_SCRIPT" ]]; then
    echo "ERROR: --do <sim/script.do> is required." >&2
    exit 2
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIN_WORK_WSL="/mnt/d/questa_work/nr_phy_dv"
WIN_WORK_DOS='D:\questa_work\nr_phy_dv'
CMD_EXE="/mnt/c/Windows/System32/cmd.exe"
OUT_DIR="$REPO_DIR/build/questa/$RUN_NAME"

if [[ ! -x "$CMD_EXE" ]] || [[ ! -d "/mnt/d" ]]; then
    echo "ERROR: Windows cmd.exe or /mnt/d not accessible (run outside restricted sandbox)." >&2
    exit 1
fi

if [[ ! -f "$REPO_DIR/$DO_SCRIPT" ]]; then
    echo "ERROR: Missing do script: $REPO_DIR/$DO_SCRIPT" >&2
    exit 1
fi

echo "[run_questa_wsl] Staging sources -> $WIN_WORK_WSL/src/"
rm -rf "$WIN_WORK_WSL/src" "$WIN_WORK_WSL/reports"
mkdir -p "$WIN_WORK_WSL/src" "$WIN_WORK_WSL/build" "$WIN_WORK_WSL/reports" "$OUT_DIR"

for dir in rtl cmodel tb sim formal; do
    if [[ -d "$REPO_DIR/$dir" ]]; then
        cp -r "$REPO_DIR/$dir" "$WIN_WORK_WSL/src/$dir"
    fi
done

BAT_PATH="$WIN_WORK_WSL/run_job.bat"
{
    printf '@echo off\r\n'
    printf 'set PATH=C:\\questasim64_2024.1\\win64;C:\\Strawberry\\c\\bin;%%PATH%%\r\n'
    printf 'cd /d %s\r\n' "$WIN_WORK_DOS"

    if [[ -n "$DPI_LIB" ]]; then
        if [[ ${#DPI_SRCS[@]} -eq 0 ]]; then
            echo "ERROR: --dpi-lib requires at least one --dpi-src file." >&2
            exit 2
        fi
        WIN_SRCS=""
        for s in "${DPI_SRCS[@]}"; do
            s_win="${s//\//\\}"
            WIN_SRCS="$WIN_SRCS src\\${s_win}"
        done
        printf 'echo [Windows DPI-C] Compiling %s.dll ...\r\n' "$DPI_LIB"
        printf 'C:\\Strawberry\\c\\bin\\g++.exe -shared -O2 -std=c++17 -IC:\\questasim64_2024.1\\include -Isrc\\cmodel\\include%s -static-libgcc -static-libstdc++ -o build\\%s.dll\r\n' "$WIN_SRCS" "$DPI_LIB"
        printf 'if %%ERRORLEVEL%% neq 0 exit /b %%ERRORLEVEL%%\r\n'
    fi

    DO_WIN="src\\${DO_SCRIPT//\//\\}"
    printf 'echo [Windows QuestaSim] Running %s ...\r\n' "$DO_WIN"
    printf 'set RUN_NAME=%s\r\n' "$RUN_NAME"
    printf 'set UVM_TEST=%s\r\n' "$UVM_TEST"
    printf 'set SV_SEED=%s\r\n' "$SV_SEED"
    if [[ -n "$VLOG_EXTRA" ]]; then
        printf 'set VLOG_EXTRA=%s\r\n' "$VLOG_EXTRA"
    else
        printf 'set VLOG_EXTRA=\r\n'
    fi
    if [[ -n "$VSIM_EXTRA" ]]; then
        printf 'set VSIM_EXTRA=%s\r\n' "$VSIM_EXTRA"
    else
        printf 'set VSIM_EXTRA=\r\n'
    fi
    printf 'C:\\questasim64_2024.1\\win64\\vsim.exe -c -do "do src/%s; quit -f" -l reports\\transcript\r\n' "${DO_SCRIPT//\\//}"
    printf 'exit /b %%ERRORLEVEL%%\r\n'
} > "$BAT_PATH"

echo "[run_questa_wsl] Executing Windows QuestaSim 2024.1 ($RUN_NAME)..."
set +e
"$CMD_EXE" /c "${WIN_WORK_DOS}\\run_job.bat" < /dev/null
RC=$?
set -e

echo "[run_questa_wsl] Syncing reports -> $OUT_DIR/"
cp -f "$WIN_WORK_WSL/reports/"* "$OUT_DIR/" 2>/dev/null || true

if [[ $RC -ne 0 ]]; then
    echo "ERROR: QuestaSim job failed with exit code $RC (see $OUT_DIR/transcript)" >&2
    exit $RC
fi

if [[ ! -f "$OUT_DIR/transcript" ]]; then
    echo "ERROR: Missing transcript in $OUT_DIR/transcript" >&2
    exit 1
fi

if grep -Eq '^\*\* (Error|Fatal):|^# \*\* (Error|Fatal)|^# Cannot open macro file:|^# Error loading design|^# UVM_ERROR :[[:space:]]+[1-9][0-9]*|^# UVM_FATAL :[[:space:]]+[1-9][0-9]*' "$OUT_DIR/transcript"; then
    echo "ERROR: Compile/UVM/runtime errors detected in $OUT_DIR/transcript:" >&2
    grep -E '^\*\* (Error|Fatal):|^# \*\* (Error|Fatal)|^# Cannot open macro file:|^# Error loading design|^# UVM_ERROR :|^# UVM_FATAL :' "$OUT_DIR/transcript" >&2 || true
    exit 1
fi

echo "[run_questa_wsl] PASS ($RUN_NAME) — logs & UCDB synced to $OUT_DIR/"
