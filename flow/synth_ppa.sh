#!/usr/bin/env bash
# ==============================================================================
# Yosys Reference PPA Snapshot for nr_pdsch_tx_top:
#   1. IHP SG13G2 130nm standard-cell logic + unmapped SRAM ($mem_v2) macros
#   2. Xilinx 7-Series (xc7) FPGA LUT6 / FF / DSP48E1 / CARRY4 utilization
# ==============================================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EDA_BIN="/home/moonis/auto_job_seeker/.eda_tools/envs/dft/bin"
YOSYS="$EDA_BIN/yosys"
LIB_PATH="/home/moonis/auto_job_seeker/.eda_tools/pdk/ihp-sg13g2/libs.ref/sg13g2_stdcell/lib/sg13g2_stdcell_typ_1p20V_25C.lib"
OUT_DIR="$ROOT_DIR/build/ppa"

RTL_SRCS="rtl/pkg/nr_phy_pkg.sv rtl/common/axis_skid_buf.sv rtl/csr/nr_axi4l_csr.sv \
          rtl/phy/nr_crc_gen.sv rtl/phy/nr_gold_scrambler.sv rtl/phy/nr_qam_mapper.sv \
          rtl/phy/nr_re_dmrs_mapper.sv rtl/phy/nr_ifft_cp.sv rtl/top/nr_pdsch_tx_top.sv"

mkdir -p "$OUT_DIR"

if [[ ! -f "$LIB_PATH" ]]; then
    echo "ERROR: Missing IHP SG13G2 Liberty file: $LIB_PATH" >&2
    exit 1
fi

echo "[PPA] 1/2 Running Yosys IHP SG13G2 (130nm typ 1.20V 25C) synthesis..."
(
    cd "$ROOT_DIR"
    PATH="$EDA_BIN:/usr/bin:/bin" "$YOSYS" -l "$OUT_DIR/sg13g2_synth.log" -q -p \
        "read_slang --top nr_pdsch_tx_top $RTL_SRCS; \
         hierarchy -check -top nr_pdsch_tx_top; \
         proc; opt; fsm; opt; wreduce; opt; memory -nomap; opt; techmap; opt; \
         dfflibmap -liberty $LIB_PATH; \
         abc -liberty $LIB_PATH -script \"+strash;balance;map\"; \
         clean; \
         stat -liberty $LIB_PATH"
)

echo "[PPA] 2/2 Running Yosys Xilinx 7-Series (xc7) FPGA synthesis..."
(
    cd "$ROOT_DIR"
    PATH="$EDA_BIN:/usr/bin:/bin" "$YOSYS" -l "$OUT_DIR/xc7_synth.log" -q -p \
        "read_slang --top nr_pdsch_tx_top $RTL_SRCS; \
         synth_xilinx -family xc7 -top nr_pdsch_tx_top -run :map_memory; \
         memory -nomap; \
         synth_xilinx -family xc7 -top nr_pdsch_tx_top -run fine:map_ffs; \
         abc -lut 6 -script \"+strash;balance;if -K 6\"; \
         clean; \
         stat"
)

echo "[PPA] Synthesis logs written to $OUT_DIR/"
