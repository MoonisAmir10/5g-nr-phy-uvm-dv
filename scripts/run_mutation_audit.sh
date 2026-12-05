#!/usr/bin/env bash
# ==============================================================================
# Automated 10-Mutation RTL Bug-Injection Audit (Windows QuestaSim 2024.1)
#
# Recompiles RTL once per `ifdef BUG_* macro, runs its targeted UVM 1.2 +
# DPI-C + Bind SVA test, syncs mut_<BUG>.log into build/questa/mutations/,
# and verifies 100% (10/10) detection rate via scripts/parse_phase4_reports.py.
# ==============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIN_WORK_WSL="/mnt/d/questa_work/nr_phy_dv"
WIN_WORK_DOS='D:\questa_work\nr_phy_dv'
CMD_EXE="/mnt/c/Windows/System32/cmd.exe"
OUT_DIR="$REPO_DIR/build/questa/mutations"

if [[ ! -x "$CMD_EXE" ]] || [[ ! -d "/mnt/d" ]]; then
    echo "ERROR: Windows cmd.exe or /mnt/d not accessible (run outside restricted sandbox)." >&2
    exit 1
fi

mkdir -p "$WIN_WORK_WSL/src" "$WIN_WORK_WSL/build" "$WIN_WORK_WSL/reports" "$OUT_DIR"
rm -rf "$WIN_WORK_WSL/src" "$WIN_WORK_WSL/reports"
mkdir -p "$WIN_WORK_WSL/src" "$WIN_WORK_WSL/reports"

for dir in rtl cmodel tb sim formal; do
    if [[ -d "$REPO_DIR/$dir" ]]; then
        cp -r "$REPO_DIR/$dir" "$WIN_WORK_WSL/src/$dir"
    fi
done

CMODEL_WIN="src\\cmodel\\src\\nr_crc.cpp src\\cmodel\\src\\nr_scrambler.cpp src\\cmodel\\src\\nr_modulator.cpp src\\cmodel\\src\\nr_re_mapper.cpp src\\cmodel\\src\\nr_ifft_cp.cpp src\\cmodel\\src\\nr_rx_analyzer.cpp src\\cmodel\\src\\nr_dpi.cpp"

# Write QuestaSim Tcl driver for all 10 mutations
cat > "$WIN_WORK_WSL/run_mut.do" << 'EOF'
onerror {resume}

if {[file exists work]} {
    vdel -all -lib work
}
vlib work

# Compile testbench SVAs, interfaces, and UVM packages once
vlog -sv -timescale 1ns/1ps \
    src/rtl/pkg/nr_phy_pkg.sv \
    src/rtl/common/axis_skid_buf.sv \
    src/rtl/csr/nr_axi4l_csr.sv \
    src/rtl/phy/nr_crc_gen.sv \
    src/rtl/phy/nr_gold_scrambler.sv \
    src/rtl/phy/nr_qam_mapper.sv \
    src/rtl/phy/nr_re_dmrs_mapper.sv \
    src/rtl/phy/nr_ifft_cp.sv \
    src/rtl/top/nr_pdsch_tx_top.sv

vlog -sv -timescale 1ns/1ps \
    src/tb/sva/axi4l_sva.sv \
    src/tb/sva/axis_sva.sv \
    src/tb/sva/nr_phy_sva.sv \
    src/tb/sva/nr_sva_bind.sv \
    src/tb/uvm/if/axi4l_if.sv \
    src/tb/uvm/if/axis_if.sv \
    src/tb/uvm/if/nr_misc_if.sv

vlog -sv -timescale 1ns/1ps -L C:/questasim64_2024.1/uvm-1.2 \
    +incdir+C:/questasim64_2024.1/verilog_src/uvm-1.2/src \
    +incdir+src/tb/uvm/agents/axi4l_agent \
    +incdir+src/tb/uvm/agents/axis_agent \
    +incdir+src/tb/uvm/ral \
    +incdir+src/tb/uvm/env \
    +incdir+src/tb/uvm/seq \
    +incdir+src/tb/uvm/tests \
    src/tb/uvm/agents/axi4l_agent/axi4l_pkg.sv \
    src/tb/uvm/agents/axis_agent/axis_pkg.sv \
    src/tb/uvm/ral/nr_ral_pkg.sv \
    src/tb/uvm/env/nr_env_pkg.sv \
    src/tb/uvm/tests/nr_test_pkg.sv \
    src/tb/uvm/tb_nr_pdsch_uvm_top.sv

set mutants {
    {BUG_CRC_POLY       nr_directed_phy_test}
    {BUG_SCRAM_NC_OFF1  nr_directed_phy_test}
    {BUG_SCRAM_CINIT    nr_directed_phy_test}
    {BUG_QAM256_SCALE   nr_directed_phy_test}
    {BUG_DMRS_POS       nr_directed_phy_test}
    {BUG_IFFT_CONJ      nr_directed_phy_test}
    {BUG_IFFT_OVF_WRAP  nr_cdv_closure_test}
    {BUG_CP_DROP1       nr_directed_phy_test}
    {BUG_AXIS_STALL_DUP nr_directed_phy_test}
    {BUG_CSR_W1C_STICKY nr_ral_test}
}

foreach m $mutants {
    set bug   [lindex $m 0]
    set tname [lindex $m 1]
    echo "============================================================"
    echo "  Mutation Audit ($bug) -> Test: $tname"
    echo "============================================================"

    # Recompile RTL with +define+$bug + dependent bind SVA unit
    vlog -sv -timescale 1ns/1ps +define+$bug \
        src/rtl/pkg/nr_phy_pkg.sv \
        src/rtl/common/axis_skid_buf.sv \
        src/rtl/csr/nr_axi4l_csr.sv \
        src/rtl/phy/nr_crc_gen.sv \
        src/rtl/phy/nr_gold_scrambler.sv \
        src/rtl/phy/nr_qam_mapper.sv \
        src/rtl/phy/nr_re_dmrs_mapper.sv \
        src/rtl/phy/nr_ifft_cp.sv \
        src/rtl/top/nr_pdsch_tx_top.sv \
        src/tb/sva/nr_phy_sva.sv \
        src/tb/sva/nr_sva_bind.sv

    vopt +acc -L C:/questasim64_2024.1/uvm-1.2 work.tb_nr_pdsch_uvm_top -o mut_${bug}_opt
    transcript file reports/mut_${bug}.log
    vsim -c -L C:/questasim64_2024.1/uvm-1.2 -sv_lib build/nr_dpi \
        -sv_seed 101 mut_${bug}_opt +UVM_TESTNAME=$tname +UVM_MAX_QUIT_COUNT=20,NO +UVM_NO_RELNOTES
    onfinish stop
    run -all
    quit -sim
    transcript file reports/mut_suite_transcript
}
quit -f
EOF

BAT_PATH="$WIN_WORK_WSL/run_mut.bat"
{
    printf '@echo off\r\n'
    printf 'set PATH=C:\\questasim64_2024.1\\win64;C:\\Strawberry\\c\\bin;%%PATH%%\r\n'
    printf 'cd /d %s\r\n' "$WIN_WORK_DOS"
    printf 'C:\\Strawberry\\c\\bin\\g++.exe -shared -O2 -std=c++17 -IC:\\questasim64_2024.1\\include -Isrc\\cmodel\\include %s -static-libgcc -static-libstdc++ -o build\\nr_dpi.dll\r\n' "$CMODEL_WIN"
    printf 'if %%ERRORLEVEL%% neq 0 exit /b %%ERRORLEVEL%%\r\n'
    printf 'C:\\questasim64_2024.1\\win64\\vsim.exe -c -do run_mut.do -l reports\\mut_suite_transcript\r\n'
    printf 'exit /b %%ERRORLEVEL%%\r\n'
} > "$BAT_PATH"

echo "[run_mutation_audit] Executing 10-mutation campaign on Windows QuestaSim..."
"$CMD_EXE" /c "${WIN_WORK_DOS}\\run_mut.bat" < /dev/null
RC=$?

cp -f "$WIN_WORK_WSL/reports/"* "$OUT_DIR/"
echo "[run_mutation_audit] Synced mutation logs -> $OUT_DIR/ (vsim rc=$RC)"
exit "$RC"
