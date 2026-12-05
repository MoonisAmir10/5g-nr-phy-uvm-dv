# Phase 5 AI / MCP Verification Triage Report (`nr_pdsch_tx_top`)

> **Disclaimer:** This work was created by Gemini 4 Neon.

> Audited mutation logs + Phase 4 merged/signed-off QuestaSim 2024.1 coverage reports (hole threshold `< 95.0%`).

## 1. Clustered Failure Signatures (Mutation Regression Corpus)

| Cluster ID | Category | Hits | Affected Logs | Suspected RTL | Normalized Signature |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `CL-1ec2a60a` | `RTL_DATAPATH_IFFT_IQ` | 63 | mut_BUG_CRC_POLY.log, mut_BUG_DMRS_POS.log, mut_BUG_IFFT_CONJ.log... | `rtl/phy/nr_ifft_cp.sv`, `rtl/top/nr_pdsch_tx_top.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ <TIME>: uvm_test_top.env.sb [SB_DATA] Wo` |
| `CL-4736dd1d` | `PHY_PROTOCOL_SVA` | 20 | mut_BUG_CP_DROP1.log | `rtl/phy/nr_ifft_cp.sv`, `rtl/common/axis_skid_buf.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(50) @ <TIME>: uvm_test_top.env.sb [SB_LEN] Len` |
| `CL-16159ff3` | `RTL_DATAPATH_RE_DMRS` | 19 | mut_BUG_CRC_POLY.log, mut_BUG_DMRS_POS.log, mut_BUG_SCRAM_CINIT.log... | `rtl/phy/nr_re_dmrs_mapper.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ <TIME>: uvm_test_top.env.sb [SB_DATA] Wo` |
| `CL-63653d1c` | `PHY_PROTOCOL_SVA` | 19 | mut_BUG_CP_DROP1.log | `rtl/phy/nr_ifft_cp.sv`, `rtl/common/axis_skid_buf.sv` | `** Error: [NR_PHY_SVA] IQ slot beat count mismatch on TLAST: got=<VAL> exp=<VAL>` |
| `CL-f76bd798` | `RTL_DATAPATH_QAM` | 14 | mut_BUG_CRC_POLY.log, mut_BUG_SCRAM_CINIT.log, mut_BUG_SCRAM_NC_OFF1.log | `rtl/phy/nr_qam_mapper.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ <TIME>: uvm_test_top.env.sb [SB_DATA] Wo` |
| `CL-16c34dad` | `EVM_CONSTELLATION_MISMATCH` | 11 | mut_BUG_CRC_POLY.log, mut_BUG_DMRS_POS.log, mut_BUG_IFFT_CONJ.log... | `rtl/phy/nr_qam_mapper.sv`, `rtl/phy/nr_ifft_cp.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(100) @ <TIME>: uvm_test_top.env.sb [SB_EVM] RT` |
| `CL-5c3b298c` | `RTL_DATAPATH_SCRAM` | 11 | mut_BUG_CRC_POLY.log, mut_BUG_SCRAM_CINIT.log, mut_BUG_SCRAM_NC_OFF1.log | `rtl/phy/nr_gold_scrambler.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ <TIME>: uvm_test_top.env.sb [SB_DATA] Wo` |
| `CL-ccf7a951` | `EVM_CONSTELLATION_MISMATCH` | 7 | mut_BUG_CRC_POLY.log, mut_BUG_DMRS_POS.log, mut_BUG_IFFT_CONJ.log... | `rtl/phy/nr_qam_mapper.sv`, `rtl/phy/nr_ifft_cp.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(108) @ <TIME>: uvm_test_top.env.sb [SB_EVM] Un` |
| `CL-616ea7b4` | `PHY_PROTOCOL_SVA` | 2 | mut_BUG_AXIS_STALL_DUP.log | `rtl/phy/nr_ifft_cp.sv`, `rtl/common/axis_skid_buf.sv` | `** Error: [NR_PHY_SVA] TUSER[7] slot_start mismatch at beat <N>` |
| `CL-b20bb3b8` | `SB_SLOT_FAIL` | 1 | mut_BUG_IFFT_OVF_WRAP.log | `tb/uvm/env/nr_scoreboard.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(126) @ <TIME>: uvm_test_top.env.sb [SB_FAIL] S` |
| `CL-c8e4c46f` | `RAL_CSR_MISMATCH` | 1 | mut_BUG_CSR_W1C_STICKY.log | `rtl/csr/nr_axi4l_csr.sv` | `UVM_ERROR src/tb/uvm/seq/nr_vseqs.sv(221) @ <TIME>: uvm_test_top.env.v_sqr@@seq [RAL_W1C` |
| `CL-df1bd0f4` | `TIMEOUT_OR_FATAL` | 1 | mut_BUG_AXIS_STALL_DUP.log | `tb/uvm/seq/nr_vseqs.sv`, `rtl/top/nr_pdsch_tx_top.sv` | `UVM_FATAL src/tb/uvm/seq/nr_vseqs.sv(114) @ <TIME>: uvm_test_top.env.v_sqr@@seq [TIMEOUT` |
| `CL-fc30cc1f` | `RTL_DATAPATH_CRC` | 1 | mut_BUG_CRC_POLY.log | `rtl/phy/nr_crc_gen.sv` | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ <TIME>: uvm_test_top.env.sb [SB_DATA] Wo` |

## 2. Extracted Coverage Holes & Targeted UVM Recommendations

Total extracted holes below `95.0%` (or zero-pass SVA): **18**

| Scope | Module / Object | Metric | Hit / Total (%) | Recommended UVM Action (`tb/uvm/...`) |
| :--- | :--- | :--- | :---: | :--- |
| `sva` | `rtl/csr/nr_axi4l_csr.sv` | `AssertionPassZero` | `0/1 (0.00%)` | Issue back-to-back overlapping AW/W transfers while bready==0 in axi4l_driver so awready deasserts under awvalid. |
| `sva` | `rtl/csr/nr_axi4l_csr.sv` | `AssertionPassZero` | `0/1 (0.00%)` | Drive W-before-AW writes back-to-back while bready==0 to exercise wready==0 backpressure. |
| `sva` | `rtl/csr/nr_axi4l_csr.sv` | `AssertionPassZero` | `0/1 (0.00%)` | Issue pipelined AR reads while rvalid && !rready to hold arready==0 during active arvalid. |
| `rtl` | `nr_axi4l_csr` | `Toggles` | `884/1136 (77.81%)` | Drive full-range dynamic bit patterns on nr_axi4l_csr (e.g., upper RNTI/N_ID bits, max PERF_CYC/PKT_CNT saturation or read-only tie-offs verification). |
| `rtl` | `nr_ifft_cp` | `Expressions` | `4/5 (80.00%)` | Pair DBG_TAP_SEL={TAP_CRC,TAP_SCRAM} and interleaved AXI-Lite/AXIS backpressure in nr_cdv_closure_vseq to exercise remaining Expressions terms in nr_ifft_cp. |
| `rtl` | `nr_pdsch_tx_top` | `Conditions` | `24/29 (82.75%)` | Pair DBG_TAP_SEL={TAP_CRC,TAP_SCRAM} and interleaved AXI-Lite/AXIS backpressure in nr_cdv_closure_vseq to exercise remaining Conditions terms in nr_pdsch_tx_top. |
| `rtl` | `nr_phy_pkg` | `Statements` | `175/209 (83.73%)` | Audit helper branches in nr_phy_pkg (e.g., shift==0 edge in calc_tb_cap or wrap unused paths). |
| `rtl` | `nr_gold_scrambler` | `Toggles` | `597/708 (84.32%)` | Drive full-range dynamic bit patterns on nr_gold_scrambler (e.g., upper RNTI/N_ID bits, max PERF_CYC/PKT_CNT saturation or read-only tie-offs verification). |
| `rtl` | `nr_axi4l_csr` | `Conditions` | `17/20 (85.00%)` | Pair DBG_TAP_SEL={TAP_CRC,TAP_SCRAM} and interleaved AXI-Lite/AXIS backpressure in nr_cdv_closure_vseq to exercise remaining Conditions terms in nr_axi4l_csr. |
| `rtl` | `nr_gold_scrambler` | `Expressions` | `7/8 (87.50%)` | Pair DBG_TAP_SEL={TAP_CRC,TAP_SCRAM} and interleaved AXI-Lite/AXIS backpressure in nr_cdv_closure_vseq to exercise remaining Expressions terms in nr_gold_scrambler. |
| `rtl` | `nr_ifft_cp` | `Conditions` | `19/21 (90.47%)` | Pair DBG_TAP_SEL={TAP_CRC,TAP_SCRAM} and interleaved AXI-Lite/AXIS backpressure in nr_cdv_closure_vseq to exercise remaining Conditions terms in nr_ifft_cp. |
| `rtl` | `nr_ifft_cp` | `FSM Transitions` | `10/11 (90.90%)` | Sweep mid-slot CTRL.SOFT_RST delays tightly across nr_ifft_cp sub-states (ST_DMRS_SKIP / ST_BITREV) with stall_profile=3 burst backpressure. |
| `rtl` | `nr_re_dmrs_mapper` | `Toggles` | `800/877 (91.22%)` | Drive full-range dynamic bit patterns on nr_re_dmrs_mapper (e.g., upper RNTI/N_ID bits, max PERF_CYC/PKT_CNT saturation or read-only tie-offs verification). |
| `rtl` | `nr_qam_mapper` | `Toggles` | `349/382 (91.36%)` | Drive full-range dynamic bit patterns on nr_qam_mapper (e.g., upper RNTI/N_ID bits, max PERF_CYC/PKT_CNT saturation or read-only tie-offs verification). |
| `rtl` | `nr_crc_gen` | `Conditions` | `11/12 (91.66%)` | Pair DBG_TAP_SEL={TAP_CRC,TAP_SCRAM} and interleaved AXI-Lite/AXIS backpressure in nr_cdv_closure_vseq to exercise remaining Conditions terms in nr_crc_gen. |
| `rtl` | `nr_qam_mapper` | `Expressions` | `11/12 (91.66%)` | Pair DBG_TAP_SEL={TAP_CRC,TAP_SCRAM} and interleaved AXI-Lite/AXIS backpressure in nr_cdv_closure_vseq to exercise remaining Expressions terms in nr_qam_mapper. |
| `rtl` | `nr_re_dmrs_mapper` | `FSM Transitions` | `11/12 (91.66%)` | Sweep mid-slot CTRL.SOFT_RST delays tightly across nr_re_dmrs_mapper sub-states (ST_DMRS_SKIP / ST_BITREV) with stall_profile=3 burst backpressure. |
| `rtl` | `nr_pdsch_tx_top` | `Expressions` | `53/57 (92.98%)` | Pair DBG_TAP_SEL={TAP_CRC,TAP_SCRAM} and interleaved AXI-Lite/AXIS backpressure in nr_cdv_closure_vseq to exercise remaining Expressions terms in nr_pdsch_tx_top. |
