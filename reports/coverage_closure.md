# Phase 4 Coverage Closure Report (`nr_pdsch_tx_top`)

> **Disclaimer:** This work was created by Gemini 4 Neon.

> Merged 7-run QuestaSim 2024.1 UCDB (`build/questa/phase4/phase4_merged.ucdb` raw; `phase4_signedoff.ucdb` with `sim/phase4_exclusions.do` applied): `nr_ral_test`, `nr_directed_phy_test`, `nr_cdv_closure_test`, `nr_error_corner_test`, and 3 seeds `101/202/303` of `nr_rand_stress_test`.

## 1. Aggregate RTL & Functional Closure Metrics (`u_dut`)

| Metric Category | Raw Hit / Total | Raw (%) | Signed-Off Hit / Total | Signed-Off (%) |
| :--- | :---: | :---: | :---: | :---: |
| **Statements** | `576 / 580` | 99.31% | `576 / 580` | **99.31%** |
| **Branches** | `290 / 296` | 97.97% | `290 / 295` | **98.30%** |
| **Conditions** | `112 / 127` | 88.18% | `115 / 127` | **90.55%** |
| **Expressions** | `133 / 141` | 94.32% | `133 / 141` | **94.32%** |
| **FSM States** | `13 / 13` | 100.00% | `13 / 13` | **100.00%** |
| **FSM Transitions** | `23 / 31` | 74.19% | `23 / 25` | **92.00%** |
| **Toggles** | `5714 / 6267` | 91.17% | `5714 / 6267` | **91.17%** |
| **Average `u_dut` RTL Coverage** | - | 92.16% | - | **95.09%** |
| **SVA Assertions (All Bound Interfaces)** | `17 / 20` | 85.00% | `17 / 20` | **85.00%** |
| **Functional Covergroup Bins (`cg_phy_slot`, `cg_csr_err`)** | `82 / 82` | 100.00% | `82 / 82` | **100.00%** |

## 2. Per-Module RTL Code Coverage Breakdown (Signed-Off `u_dut` Design Units)

| Design Unit | Statements | Branches | Conditions | Expressions | FSM (States / Trans) | Toggles |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `axis_skid_buf` | 100.00% (22/22) | 100.00% (16/16) | 100.00% (8/8) | - | - / - | 98.87% (263/266) |
| `nr_axi4l_csr` | 100.00% (110/110) | 98.50% (66/67) | 85.00% (17/20) | 97.05% (33/34) | - / - | 77.81% (884/1136) |
| `nr_crc_gen` | 98.24% (56/57) | 96.77% (30/31) | 91.66% (11/12) | 100.00% (11/11) | 100.00% (2/2) / 100.00% (2/2) | 99.56% (227/228) |
| `nr_gold_scrambler` | 100.00% (53/53) | 100.00% (13/13) | 100.00% (9/9) | 87.50% (7/8) | - / - | 84.32% (597/708) |
| `nr_ifft_cp` | 98.13% (105/107) | 97.36% (37/38) | 90.47% (19/21) | 80.00% (4/5) | 100.00% (6/6) / 90.90% (10/11) | 96.83% (1439/1486) |
| `nr_pdsch_tx_top` | 100.00% (104/104) | 98.64% (73/74) | 82.75% (24/29) | 92.98% (53/57) | - / - | 96.08% (1276/1328) |
| `nr_phy_pkg` | 83.73% (175/209) | 98.73% (156/158) | 95.65% (22/23) | 100.00% (6/6) | - / - | - |
| `nr_qam_mapper` | 100.00% (43/43) | 100.00% (17/17) | 100.00% (8/8) | 91.66% (11/12) | - / - | 91.36% (349/382) |
| `nr_re_dmrs_mapper` | 98.80% (83/84) | 97.43% (38/39) | 95.00% (19/20) | 100.00% (14/14) | 100.00% (5/5) / 91.66% (11/12) | 91.22% (800/877) |

## 3. Documented Unreachable RTL Exclusions (`sim/phase4_exclusions.do`)

| Design Unit | Excluded Object | Justification (`-reason EUR`) |
| :--- | :--- | :--- |
| `axis_skid_buf` | `FEC cond line/row 47 3` | Unreachable: s_ready === !skid_valid and when m_valid==0, skid_valid is always 0 |
| `axis_skid_buf` | `FEC cond line/row 64 3` | Unreachable: else-if only enters when !skid_valid, so s_ready is always 1 |
| `nr_ifft_cp` | `Branch line 249` | 3GPP NR CP length is strictly non-zero across all FFT/CP modes |
| `nr_ifft_cp` | `FEC cond line/row 249 1` | 3GPP NR CP length is strictly non-zero across all FFT/CP modes |
| `nr_ifft_cp` | `FSM trans ST_BITREV->ST_EMIT_DATA` | cp_len_w == 0 unreachable in valid 3GPP NR CP modes |
| `nr_ifft_cp` | `FSM trans ST_IFFT->ST_LOAD` | CSR gates slot_start_pulse behind !slot_busy_i |
| `nr_ifft_cp` | `FSM trans ST_BITREV->ST_LOAD` | CSR gates slot_start_pulse behind !slot_busy_i |
| `nr_ifft_cp` | `FSM trans ST_EMIT_CP->ST_LOAD` | CSR gates slot_start_pulse behind !slot_busy_i |
| `nr_re_dmrs_mapper` | `FSM trans ST_DMRS_SKIP->ST_ZERO_MEM` | CSR gates slot_start_pulse behind !slot_busy_i |
| `nr_re_dmrs_mapper` | `FSM trans ST_EMIT_SYM->ST_ZERO_MEM` | CSR gates slot_start_pulse behind !slot_busy_i |
