# Verification & Synthesis Signoff Report — `nr_pdsch_tx_top`

> **Disclaimer:** This work was created by Gemini 4 Neon.

**Target Standard:** 3GPP TS 38.211 / TS 38.212 5G NR Downlink PDSCH Baseband Transmitter  
**Signoff Simulators / EDA:** Windows QuestaSim 2024.1 (UVM 1.2 + DPI-C + UCDB), Verilator 5.054, SymbiYosys (`yowasp-sby` + `abc bmc3`), Yosys 0.71+ (`read_slang`)

---

## 1. End-to-End Signoff Scorecard (Phases 0–6)

| Phase | Verification / Flow Gate | Key Verified Metric | Status | Artifact Reference |
| :---: | :--- | :--- | :---: | :--- |
| **0** | WSL–Windows QuestaSim Bridge | UVM 1.2 + DPI-C smoke + UCDB export (`64/64` checks) | **PASS** | `scripts/run_questa_wsl.sh` |
| **1** | C++17 Reference Model + `numpy` | `24/24` `(mod × fft × cp)` modes bit-exact Stages 1–4; `max_EVM=0.0203%`, `min_SQNR=72.81 dB` | **PASS** | [phase1_cmodel_metrics.md](phase1_cmodel_metrics.md) |
| **2** | RTL Lint, Formal Proofs & Verilator Co-Sim | `Verilator` 0 warnings; `Yosys check -assert` 0 errors; `axis_skid.sby` & `axi4l_csr.sby` `PASS` (+ non-vacuous `FAIL` under bug macros); Verilator 33-slot co-sim (`fail_cnt=0`) | **PASS** | [formal/axis_skid.sby](../formal/axis_skid.sby), [formal/axi4l_csr.sby](../formal/axi4l_csr.sby) |
| **3** | Multi-Agent UVM 1.2 + RAL + Bind SVA | `nr_ral_test`, `nr_directed_phy_test`, `nr_rand_stress_test`, `nr_error_corner_test`: `UVM_ERROR=0`, `UVM_FATAL=0`, `0` SVA errors | **PASS** | [sim/run_phase3_suite.do](../sim/run_phase3_suite.do) |
| **4a** | Merged Multi-Seed CDV Closure (`7` runs, `104` slots) | Signed-off `u_dut` RTL **95.09%** (`99.31%` Stmt, `98.30%` Br, `94.32%` Expr, `90.55%` Cond, `100.00%` FSM State, `92.00%` FSM Trans, `91.17%` Toggle); **100.00%** (`82/82`) Functional Bins | **PASS** | [coverage_closure.md](coverage_closure.md), [phase4_exclusions.do](../sim/phase4_exclusions.do) |
| **4b** | Automated 10-Mutation Bug-Injection Audit | **10 / 10 (100.0%)** injected RTL `` `ifdef BUG_* `` defects caught by DPI-C Scoreboard / RAL / Bind SVA | **PASS** | [mutation_audit.md](mutation_audit.md) |
| **5** | Python Regression Collector, AI Triage & MCP Server | `7/7` `pytest` checks pass (`test_triage_mcp.py` 5/5 + `test_cmodel_3gpp.py` 2/2); `13` clustered mutation signatures; `18` mined coverage holes + UVM recommendations | **PASS** | [regression_summary.json](regression_summary.json), [triage_report.md](triage_report.md) |
| **6** | Reference Synthesis PPA & RF/DSP Plots | `IHP SG13G2` 130nm: `53,286 GE` (`0.38673 mm²` stdcell + `9` `$mem_v2` arrays); `Xilinx xc7`: `5,419` 6-LUTs, `870` FFs, `49` `DSP48E1`, `9` `$mem_v2` | **PASS** | [ppa_snapshot.md](ppa_snapshot.md), `docs/figures/*.png` |

---

## 2. Multi-Seed QuestaSim Regression Runs Summary

| Run Tag | Seed | Slots Verified | Max Unclipped EVM | `UVM_ERROR` / `UVM_FATAL` / `SVA` | Status |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `nr_ral_test` | `101` | `0` (CSR/RAL) | `0.0000%` | `0 / 0 / 0` | **PASS** |
| `nr_directed_phy_test` | `101` | `30` | `0.0204%` | `0 / 0 / 0` | **PASS** |
| `nr_cdv_closure_test` | `101` | `7` | `0.0219%` | `0 / 0 / 0` | **PASS** |
| `nr_error_corner_test` | `101` | `4` | `0.0185%` | `0 / 0 / 0` | **PASS** |
| `nr_rand_stress_test` (`+NUM_SLOTS=20`) | `101` | `21` | `0.0221%` | `0 / 0 / 0` | **PASS** |
| `nr_rand_stress_test` (`+NUM_SLOTS=20`) | `202` | `21` | `0.0225%` | `0 / 0 / 0` | **PASS** |
| `nr_rand_stress_test` (`+NUM_SLOTS=20`) | `303` | `21` | `0.0187%` | `0 / 0 / 0` | **PASS** |

---

## 3. Waiver Transparency
All 10 signoff waivers in [`sim/phase4_exclusions.do`](../sim/phase4_exclusions.do) (`-reason EUR`) correspond strictly to CSR-gated busy-start invariants (`nr_axi4l_csr` masking `slot_start_pulse` behind `!slot_busy_i`), non-zero 3GPP Cyclic Prefix lengths (`cp_len_w >= 4`), and `axis_skid_buf` `!skid_valid` invariants. Raw unexcluded coverage metrics (`92.16%` `u_dut` average) remain preserved in `build/questa/phase4/phase4_merged.ucdb`.
