# 5G NR Downlink PDSCH Baseband PHY — UVM 1.2, C++17 DPI-C & Formal DV

> **Disclaimer:** This work was created by Gemini 4 Neon.

[![Standard](https://img.shields.io/badge/3GPP-TS%2038.211%20%2F%2038.212-blue.svg)](#1-system--3gpp-phy-architecture)
[![UVM](https://img.shields.io/badge/UVM%201.2-QuestaSim%202024.1-brightgreen.svg)](#3-multi-agent-uvm-12-ral--bind-sva-testbench)
[![Mutations](https://img.shields.io/badge/Mutation%20Audit-10%2F10%20CAUGHT%20(100%25)-success.svg)](reports/mutation_audit.md)
[![Coverage](https://img.shields.io/badge/RTL%20%2F%20Func%20Cov-95.09%25%20%2F%20100%25-informational.svg)](reports/coverage_closure.md)
[![Formal](https://img.shields.io/badge/Formal-SymbiYosys%20BMC%20PASS-blueviolet.svg)](formal/axis_skid.sby)

End-to-end **Design Verification (DV)** and **C++17 Reference Modeling** showcase for a synthesizable **3GPP 5G NR Downlink PDSCH Baseband Transmitter SoC IP (`nr_pdsch_tx_top`)**, built to production verification standards:

* **Bit-Accurate C++17 3GPP PHY Model + DPI-C (`cmodel/`):** Transport-block CRC (`CRC-24A` / `CRC-16`), TS 38.211 Gold PRBS Scrambler ($N_c = 1600$ fast-forward & per-symbol re-init), Gray-mapped `QPSK` / `16-QAM` / `64-QAM` / `256-QAM` (`Q2.14` fixed-point), PRB + Type-1 DM-RS Resource Element Grid Mapper, and configurable `64`/`128`/`256`-point Radix-$2^2$ SDF IFFT with Normal/Extended Cyclic Prefix and FFT/AWGN EVM/BER analyzer.
* **Synthesizable SystemVerilog RTL (`rtl/`):** Full `nr_pdsch_tx_top` datapath with `AXI4-Lite` CSR slave (`W1C` IRQs, `SLVERR` decoding, illegal-config sticky guards, PMU cycle/packet counters), 2-entry elastic `AXI4-Stream` skid buffer, and `DBG_TAP_SEL` hardware stage isolation (`IQ_OUT`, `CRC`, `SCRAM`, `QAM`, `RE_GRID`).
* **Multi-Agent UVM 1.2 + RAL + Bind SVA + Formal (`tb/`, `formal/`):** Reusable `axi4l_agent` + UVM RAL (`uvm_reg_hw_reset_seq`, `bit_bash`, frontdoor/backdoor `reg_access`) + dual-role `axis_agent` (master bubble & `uvm_callback` error injection, reactive burst-stall slave) + DPI-C predictor/scoreboard + `bind` protocol/PHY SVAs + SymbiYosys formal proofs.
* **CDV Closure & 10-Mutation Proof (`reports/`):** **95.09%** signed-off `u_dut` RTL coverage (`99.31%` statements, `98.30%` branches, `100.00%` FSM states), **100.00% (`82/82`)** functional covergroup closure across `7` merged QuestaSim runs (`104` slots, `max_EVM=0.0225%`), and **10/10 (100%)** injected `` `ifdef BUG_* `` RTL defect detection.
* **Python Regression, AI Triage & Stdio MCP Server (`scripts/`):** Automated failure signature clustering (`13` normalized clusters across all `10` mutant logs), UCDB/SVA hole mining with targeted UVM constraint recommendations, and a JSON-RPC 2.0 stdio **Model Context Protocol (`MCP`)** server verified by `pytest`.

---

## 1. System & 3GPP PHY Architecture

```mermaid
flowchart LR
    AXI4L["AXI4-Lite CSRs<br/>(nr_axi4l_csr + W1C + PMU)"] --> TOP["nr_pdsch_tx_top Control & Unpack"]
    TB["s_axis_tb (32-bit)"] --> UNPACK["Byte Unpacker +<br/>EOF / Underflow / Overflow"]
    UNPACK --> CRC["Stage 1: nr_crc_gen<br/>CRC24A / CRC16"]
    CRC --> SCRAM["Stage 2: nr_gold_scrambler<br/>TS 38.211 Nc=1600 LFSR"]
    SCRAM --> QAM["Stage 3: nr_qam_mapper<br/>QPSK / 16 / 64 / 256-QAM Q2.14"]
    QAM --> RE["Stage 4: nr_re_dmrs_mapper<br/>PRB Grid + Type-1 DM-RS Pilots"]
    RE --> IFFT["Stage 5: nr_ifft_cp<br/>64/128/256 SDF IFFT + CP"]
    CRC -. "DBG_TAP_SEL=1..4" .-> TAPMUX["Byte Packer &<br/>Debug Tap Mux"]
    SCRAM -.-> TAPMUX
    QAM -.-> TAPMUX
    RE -.-> TAPMUX
    IFFT --> TAPMUX
    TAPMUX --> SKID["axis_skid_buf<br/>(2-Deep Elastic)"]
    SKID --> IQ["m_axis_iq (32-bit IQ + TUSER)"]
```

---

## 2. C++17 Reference Model & RF/DSP Verification Plots

Independent `numpy.fft` cross-validation ([gen_3gpp_vectors.py](scripts/gen_3gpp_vectors.py)) and standalone C++17 sweeps verify **100% bit-exact Stages 1–4** across all `24/24` `(mod_order × fft_size × cp_type)` combinations with `0` saturation clips, unclipped fixed-point TX→RX **max EVM = 0.0225%** on `256-QAM` (well inside the 3GPP TS 38.104 `3.5%` limit), and **min SQNR = 72.81 dB**.

![3GPP 5G NR QAM Constellations & AWGN SER Waterfall](docs/figures/nr_constellations_evm.png)

---

## 3. Multi-Agent UVM 1.2, RAL, Bind SVA & Closure Results

```mermaid
flowchart TB
    VSEQ["nr_virtual_sequencer<br/>(RAL / Directed / Closure / Error / Rand Stress)"]
    VSEQ --> AXIL_AGT["axi4l_agent + nr_reg_block (RAL + Backdoor)"]
    VSEQ --> AXIS_TX["axis_tx_agent (Master + uvm_callback Errors)"]
    VSEQ --> AXIS_RX["axis_rx_agent (Reactive TREADY Stall Profiles 0..3)"]
    AXIL_AGT --> MON_FWD["Monitor Analysis Ports"]
    AXIS_TX --> MON_FWD
    MON_FWD --> PRED["nr_dpi_predictor -> lib/nr_dpi.dll (C++17)"]
    PRED --> SB["nr_scoreboard (Bit-Exact Stage Tap + Q2.14 EVM)"]
    AXIS_RX --> SB
    MON_FWD --> COV["nr_cov_collector (cg_phy_slot + cg_err_events)"]
    SVA["Bind SVAs (axi4l_sva, axis_sva, nr_phy_sva)"] -. "non-intrusive bind" .-> DUT["nr_pdsch_tx_top"]
```

![QuestaSim CDV Closure & 10/10 Mutation Audit](docs/figures/dv_coverage_mutation.png)

* **Full QuestaSim CDV & Exclusions Report:** [reports/coverage_closure.md](reports/coverage_closure.md) & [sim/phase4_exclusions.do](sim/phase4_exclusions.do)
* **Full 10/10 Bug-Injection Mutation Matrix:** [reports/mutation_audit.md](reports/mutation_audit.md)
* **SymbiYosys Formal Proofs (`yowasp-sby` / `abc bmc3`):**
  * [formal/axis_skid.sby](formal/axis_skid.sby) (`depth 24`): **PASS** cleanly; proved non-vacuous (**FAIL**) when `BUG_AXIS_STALL_DUP` is injected.
  * [formal/axi4l_csr.sby](formal/axi4l_csr.sby) (`depth 20`): **PASS** cleanly; proved non-vacuous (**FAIL**) when `BUG_CSR_W1C_STICKY` is injected.

---

## 4. Python / MCP Verification Triage Toolkit (Phase 5)

[scripts/dv_mcp_server.py](scripts/dv_mcp_server.py) implements a stdio JSON-RPC 2.0 **Model Context Protocol (`MCP`)** server enabling LLM/agent workflows to query regression status, cluster failures, inspect coverage gaps, and launch targeted UVM seeds:

| MCP Tool | Backing Engine | Description |
| :--- | :--- | :--- |
| `get_regression_status` | `scripts/run_regression.py` | Aggregates QuestaSim runs, UCDB coverage totals & `10/10` mutation state |
| `list_coverage_holes` | `scripts/dv_ai_triage.py` | Extracts RTL DU misses `< threshold_pct`, zero-pass SVAs & uncovered CG bins |
| `inspect_failure_cluster` | `scripts/dv_ai_triage.py` | Normalizes timestamps/indices into domain clusters (`RTL_DATAPATH_*`, `RAL_*`, `*_SVA`) |
| `suggest_uvm_constraints` | `scripts/dv_ai_triage.py` | Maps uncovered holes to concrete UVM sequence/driver stimulus actions |
| `run_single_test_seed` | `scripts/run_regression.py` | Validates allowlisted UVM tests (`--dry-run` or batch QuestaSim execution) |

See [reports/triage_report.md](reports/triage_report.md) for the live clustered triage & hole report (`pytest`: `7/7` tests pass in `tests/`).

---

## 5. Reference Pre-Layout Synthesis PPA Snapshot (Phase 6)

Generated via [flow/synth_ppa.sh](flow/synth_ppa.sh) using Yosys 0.71+ (`read_slang` + `+strash;balance;map`; memories kept unmapped via `memory -nomap` as SRAM/BRAM macro candidates):

| Target Flow | Combinational / Logic Metric | Sequential / DSP / Memory | Source |
| :--- | :--- | :--- | :--- |
| **ASIC `IHP SG13G2` (130nm, 1.20V 25°C)** | `36,517` stdcells, `386,726.58 um²` (`53,286 GE`) | `870` FFs (`11.02%` area) + `9` `$mem_v2` arrays | [reports/ppa_snapshot.md](reports/ppa_snapshot.md) |
| **FPGA Xilinx 7-Series (`xc7`)** | `5,419` 6-LUTs, `632` `CARRY4`, `183` I/O | `870` FFs, `49` `DSP48E1`, `9` `$mem_v2` arrays | [reports/ppa_snapshot.md](reports/ppa_snapshot.md) |

---

## 6. Reproducing All Verification Gates

```bash
cd projects/5g-nr-phy-uvm-dv

# Phase 1: C++17 unit tests, AWGN sweeps & Python numpy 24-mode cross-validation
make test-cmodel

# Phase 2: Verilator lint + 33-slot DPI-C co-sim, Yosys check & SymbiYosys formal proofs
make phase2

# Phase 3-4: Windows QuestaSim 2024.1 UVM 1.2 regression, CDV closure & 10-mutation audit
make phase3
make phase4

# Phase 5-6: Regression JSON, AI failure triage, MCP pytest, PPA synthesis & figures
make phase5
make phase6
```

Full milestone signoff summary: [reports/signoff_report.md](reports/signoff_report.md) | Detailed design specs: [docs/nr_phy_spec.md](docs/nr_phy_spec.md) & [docs/dv_plan.md](docs/dv_plan.md).
