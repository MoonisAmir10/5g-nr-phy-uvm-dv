# 5G NR PDSCH Baseband Transmitter — Design Verification Plan (`dv_plan.md`)

> **Disclaimer:** This work was created by Gemini 4 Neon.

> **DUT:** `nr_pdsch_tx_top` (`docs/nr_phy_spec.md`)
> **Verification Flow:** Hybrid **QuestaSim 2024.1 (Windows Host)** for UVM 1.2 + RAL + Constrained-Random + SVA + UCDB + **WSL Open-Source Companion** (`C++17`, `Verilator 5.054`, `Yosys`, `SymbiYosys`, `Python 3`/`pytest`)

---

## 1. Verification Objectives & Multi-Tier Strategy

1. **Algorithmic Equivalence (`C++17` ↔ `Python numpy` ↔ `SystemVerilog RTL`):**
   - Verify 3GPP TS 38.211/38.212 bit-level transforms (`CRC24A`, `CRC16`, `Gold N_c=1600` scrambler, Gray QPSK/16/64/256-QAM, PRB + DM-RS mapping) **bit-exactly** across all stage boundaries via `CTRL.DBG_TAP_SEL`.
   - Verify end-to-end fixed-point `Q1.15` Radix-$2^2$ SDF IFFT + CP insertion against the C++17 bit-accurate `nr_ifft_cp` model (`<= 2 LSB` fixed-point tolerance) and floating-point C++ RX EVM/BER analyzer (**`< 1.0%` 256-QAM EVM**, well inside 3GPP TS 38.104 `3.5%` ceiling).
2. **Reusable Protocol & SoC Verification (UVM 1.2 + RAL + SVA + Formal):**
   - Verify `AXI4-Lite` CSRs (`frontdoor`, `backdoor`, `hw_reset`, `bit_bash`, `W1C` IRQs, `SLVERR`) via UVM RAL.
   - Prove `AXI4-Stream` backpressure safety (`no drops`, `no duplicates`, `TVALID`/`TDATA`/`TLAST` hold stability across stalls) both formally in **SymbiYosys** (`BMC` + `k-induction`) and dynamically via reactive UVM `axis_rx_agent` stall stress.
3. **Coverage-Driven Closure & Mutation Proof:**
   - Merge multi-seed QuestaSim `.ucdb` runs (`vcover merge`), closing **>= 98% functional cross-coverage** and **>= 95% RTL code coverage**.
   - Prove scoreboard/SVA bug-catching effectiveness via **10 selectable `` `ifdef BUG_* `` RTL mutations** achieving **100% detection rate** (`10/10` caught).

---

## 2. Verification Feature Traceability Matrix

| ID | Category | Target Feature / Scenario | Verification Method | Checker / Pass Criterion |
| :--- | :--- | :--- | :--- | :--- |
| `DV-RAL-01` | RAL | Power-on reset values for all CSRs (`0x00..0x28`) | `uvm_reg_hw_reset_seq` | Front-door reads match spec reset |
| `DV-RAL-02` | RAL | RW bit-bash, RO protection & `VERSION` constancy | `uvm_reg_bit_bash_seq` | No alias/write-to-RO failures |
| `DV-RAL-03` | RAL | `W1C` `IRQ_STAT` & masked `irq_o` gating | Directed RAL sequence | Only enabled bits drive `irq_o` |
| `DV-RAL-04` | RAL | Backdoor `peek`/`poke` vs frontdoor bus consistency | `uvm_reg_access_seq` | Backdoor == Frontdoor across CSRs |
| `DV-RAL-05` | AXI4-L | Unmapped address `SLVERR` & partial `WSTRB` writes | UVM directed + `axi4l_sva` | `BRESP/RRESP == 2'b10`, byte enables hold |
| `DV-PHY-01` | Stage 1 | `CRC24A` (`0x1864CFB`), `CRC16` (`0x11021`), bypass & unaligned `TKEEP` | `DBG_TAP_SEL=1` + DPI-C SB | 100% bit-exact match vs C++ |
| `DV-PHY-02` | Stage 2 | Gold `x1/x2` `N_c=1600`, `c_init` (`RNTI`, `N_ID`, `q`), per-sym re-init | `DBG_TAP_SEL=2` + DPI-C SB | 100% bit-exact match vs C++ |
| `DV-PHY-03` | Stage 3 | `QPSK`, `16-QAM`, `64-QAM`, `256-QAM` `Q1.15` Gray LUT + zero-pad | `DBG_TAP_SEL=3` + DPI-C SB | 100% symbol-exact match vs C++ |
| `DV-PHY-04` | Stage 4 | `START_RB`, `NUM_RB`, guard/DC zeros, Type-1 DM-RS pilot insertion | `DBG_TAP_SEL=4` + DPI-C SB | 100% grid-exact match vs C++ |
| `DV-PHY-05` | Stage 5 | `64/128/256`-pt SDF IFFT + Normal/Extended CP scaling & ordering | End-to-end UVM + DPI-C SB | Bit-exact / `<= 2 LSB` + EVM `< 1.0%` |
| `DV-PHY-06` | Config | Back-to-back mixed numerology slots without `SOFT_RST` | `nr_rand_stress_test` | Exact frame count, `PKT_CNT` increment |
| `DV-AXI-01` | AXI4-S | Upstream `s_axis_tb` inter-beat idle bubbles (`TVALID=0`) | Constrained-random Tx + SVA | Zero underflow corruption |
| `DV-AXI-02` | AXI4-S | Downstream `m_axis_iq` random & bursty 0–90% `TREADY` backpressure | Reactive Rx stall + SVA + SBY | Zero dropped/duplicated I/Q samples |
| `DV-ERR-01` | Corner | Illegal `FFT_SIZE`, `NUM_RB==0`, `RB` out-of-bounds, `TB_LEN` overflow | `nr_error_corner_test` | `CFG_ERR=1`, no `BUSY`, safe recovery |
| `DV-ERR-02` | Reset | Mid-slot `SOFT_RST` & async `rst_n` followed immediately by valid slot | Directed + random interrupt | Clean flush, zero stale sample leakage |
| `DV-ERR-03` | Flow | `START_SLOT` asserted while `BUSY==1` (ignored/error policy) | Directed + SVA | Running slot undisturbed |
| `DV-SVA-01..08` | Protocol | `AXI4-Lite` & `AXI4-Stream` stability, `TLAST` alignment, no X/Z on valid | `bind` SVAs + `yowasp-sby` | Zero assertion failures; formal PROVED |

---

## 3. Functional Coverage & Code Coverage Closure Targets

### 3.1 Functional Covergroups (`nr_cov_collector.sv`)
- `cp_mod_order`: `{QPSK, QAM16, QAM64, QAM256}`
- `cp_fft_size`: `{FFT64, FFT128, FFT256}`
- `cp_cp_type`: `{NORMAL_CP, EXTENDED_CP}`
- `cp_crc_cfg`: `{CRC24A, CRC16, CRC_BYPASS}`
- `cp_scram_en`: `{OFF, ON}` + `cp_reinit_sym`: `{0, 1}`
- `cp_rb_alloc`: `{min_1rb, partial_rb, max_rb}` respecting FFT PRB limits
- `cp_dmrs_mode`: `{no_dmrs, single_dmrs, multi_dmrs}`
- `cp_stall_profile`: `{none (0%), light (10–30%), heavy (60–90%)}`
- `cp_err_events`: `{cfg_err_fft, cfg_err_rb, cfg_err_len, soft_rst_midslot}`
- **Crosses:**
  - `cx_mod_fft_cp`: `cp_mod_order x cp_fft_size x cp_cp_type` (`4 × 3 × 2 = 24` valid bins)
  - `cx_mod_stall`: `cp_mod_order x cp_stall_profile`
  - `cx_crc_scram`: `cp_crc_cfg x cp_scram_en`

### 3.2 Closure Thresholds
- **Functional Covergroup Coverage:** `>= 98.0%` across merged multi-seed UCDB (`build/questa/merged.ucdb`).
- **RTL Code Coverage (QuestaSim `bcefst`):** `>= 95.0%` average (`>= 95%` statement, `>= 92%` branch/condition, `>= 95%` FSM state/transition, `>= 90%` toggle).

---

## 4. Planned Phase 4 Bug-Injection Mutation Matrix

To prove the verification environment never passes vacuously, Phase 4 verifies all 10 RTL mutations independently trigger non-zero `UVM_ERROR` / SVA failures:

| Macro (`+define+...`) | Target RTL Module | Injected Defect | Expected Catching Mechanism |
| :--- | :--- | :--- | :--- |
| `BUG_CRC_POLY` | `nr_crc_gen.sv` | Flip 1 bit in CRC24A generator polynomial | Stage-1 DPI-C SB + end-to-end SB |
| `BUG_SCRAM_NC_OFF1` | `nr_gold_scrambler.sv` | Fast-forward Gold sequence to `N_c = 1599` instead of `1600` | Stage-2 DPI-C SB mismatch |
| `BUG_SCRAM_CINIT` | `nr_gold_scrambler.sv` | Swap `RNTI` shift bit (`<< 14` instead of `<< 15`) | Stage-2 DPI-C SB (`RNTI > 0`) |
| `BUG_QAM256_SCALE` | `nr_qam_mapper.sv` | Wrong normalization constant on `256-QAM` | Stage-3 DPI-C SB + high 256-QAM EVM |
| `BUG_DMRS_POS` | `nr_re_dmrs_mapper.sv` | Place DM-RS on odd subcarriers instead of even | Stage-4 DPI-C SB (`DMRS_SYM_MASK != 0`) |
| `BUG_IFFT_CONJ` | `nr_ifft_cp.sv` | Omit twiddle conjugation (computes FFT instead of IFFT) | End-to-end DPI-C IFFT SB |
| `BUG_IFFT_OVF_WRAP` | `nr_ifft_cp.sv` | Wrap instead of saturate on Q1.15 butterfly overflow | Peak-PAPR test DPI-C SB |
| `BUG_CP_DROP1` | `nr_ifft_cp.sv` | Emit `N_CP - 1` cyclic prefix samples | `nr_phy_sva` (`TLAST`/sample count) + SB |
| `BUG_AXIS_STALL_DUP` | `nr_pdsch_tx_top.sv` | Re-send sample when `m_axis_iq_tready == 0` | `axis_sva` + reactive stall UVM SB |
| `BUG_CSR_W1C_STICKY` | `nr_axi4l_csr.sv` | `IRQ_STAT` fails to clear on write-1 | `nr_ral_test` W1C check |

---

## 5. LLM / MCP Verification Automation Integration (Phase 5)
- Multi-seed regression logs (`build/questa/<test>_seed<N>/transcript`) and UCDB reports are digested by `scripts/dv_ai_triage.py` into machine-readable JSON (`reports/regression_summary.json`, `reports/triage_report.md`).
- `scripts/dv_mcp_server.py` exposes JSON-RPC/stdio MCP tools (`get_regression_status`, `list_coverage_holes`, `inspect_failure_cluster`, `suggest_uvm_constraints`, `run_single_test_seed`) validated via `pytest`, demonstrating AI-assisted coverage closure and root-cause triage workflows.
