# Phase 4 RTL Mutation Injection Audit Report

> **Disclaimer:** This work was created by Gemini 4 Neon.

> **Detection Score: 10 / 10 (100.0%)** under QuestaSim 2024.1 UVM 1.2 + Bind SVA + C++17 DPI-C.

| # | Mutation Macro | Target RTL Module | Targeted Test | UVM Errors | SVA Hits | Status | First Catch Signature |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :--- |
| 1 | `BUG_CRC_POLY` | `nr_crc_gen.sv` | `nr_directed_phy_test` | 20 | 0 | **CAUGHT** | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ 925000: uvm_test_top.env.sb [SB_DATA] Word mismatch tap=1 idx=` |
| 2 | `BUG_SCRAM_NC_OFF1` | `nr_gold_scrambler.sv` | `nr_directed_phy_test` | 20 | 0 | **CAUGHT** | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ 1805000: uvm_test_top.env.sb [SB_DATA] Word mismatch tap=2 idx` |
| 3 | `BUG_SCRAM_CINIT` | `nr_gold_scrambler.sv` | `nr_directed_phy_test` | 20 | 0 | **CAUGHT** | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ 1805000: uvm_test_top.env.sb [SB_DATA] Word mismatch tap=2 idx` |
| 4 | `BUG_QAM256_SCALE` | `nr_qam_mapper.sv` | `nr_directed_phy_test` | 20 | 0 | **CAUGHT** | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ 168345000: uvm_test_top.env.sb [SB_DATA] Word mismatch tap=0 i` |
| 5 | `BUG_DMRS_POS` | `nr_re_dmrs_mapper.sv` | `nr_directed_phy_test` | 20 | 0 | **CAUGHT** | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ 15875000: uvm_test_top.env.sb [SB_DATA] Word mismatch tap=4 id` |
| 6 | `BUG_IFFT_CONJ` | `nr_ifft_cp.sv` | `nr_directed_phy_test` | 20 | 0 | **CAUGHT** | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ 32795000: uvm_test_top.env.sb [SB_DATA] Word mismatch tap=0 id` |
| 7 | `BUG_IFFT_OVF_WRAP` | `nr_ifft_cp.sv` | `nr_cdv_closure_test` | 7 | 0 | **CAUGHT** | `UVM_ERROR src/tb/uvm/env/nr_scoreboard.sv(65) @ 167415000: uvm_test_top.env.sb [SB_DATA] Word mismatch tap=0 i` |
| 8 | `BUG_CP_DROP1` | `nr_ifft_cp.sv` | `nr_directed_phy_test` | 20 | 19 | **CAUGHT** | `** Error: [NR_PHY_SVA] IQ slot beat count mismatch on TLAST: got=270 exp=273` |
| 9 | `BUG_AXIS_STALL_DUP` | `axis_skid_buf.sv` | `nr_directed_phy_test` | 1 | 2 | **CAUGHT** | `** Error: [NR_PHY_SVA] TUSER[7] slot_start mismatch at beat 1` |
| 10 | `BUG_CSR_W1C_STICKY` | `nr_axi4l_csr.sv` | `nr_ral_test` | 1 | 0 | **CAUGHT** | `UVM_ERROR src/tb/uvm/seq/nr_vseqs.sv(221) @ 16525000: uvm_test_top.env.v_sqr@@seq [RAL_W1C] irq_o remained hig` |
