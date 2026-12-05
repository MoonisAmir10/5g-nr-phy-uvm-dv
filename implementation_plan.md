# 3GPP 5G NR PDSCH Baseband Transmitter — C++17 DPI-C Reference Model & Multi-Agent UVM 1.2 Design Verification (`nr_pdsch_tx_top`)

> **Disclaimer:** This work was created by Gemini 4 Neon.

> **Project Root:** `projects/5g-nr-phy-uvm-dv/`
> **Target Role Alignment:** Apple Role `200697482` — *Early Career - Design Verification Engineer for Cellular Baseband (m/f/d)* (Munich, Hardware Engineering)
> **DUT Scope:** 3GPP TS 38.211 / TS 38.212 **5G NR Downlink PDSCH Baseband Transmitter** (`AXI4-Lite` CSRs + `AXI4-Stream` Transport Block In → `CRC24A/16` → `Gold Scrambler` → `QPSK/16/64/256-QAM Mapper` → `RE + DM-RS Pilot Mapper` → `64/128/256-pt Radix-2² SDF IFFT + Cyclic Prefix Inserter` → `AXI4-Stream Q1.15 I/Q Out` + `IRQ`)
> **Verification Stack:** Siemens **QuestaSim 2024.1** (Windows host via WSL batch bridge: IEEE 1800 SystemVerilog + **UVM 1.2** + **UVM RAL** + **DPI-C** + **SVA** + **UCDB**) + WSL **C++17** (`g++`/`clang++`), **Verilator 5.054**, **Yosys 0.71+**, **SymbiYosys (`yowasp-sby`)**, and **Python 3** (`numpy`, `matplotlib`, `pytest`, MCP server)

---

## 1. Executive Summary & Apple Baseband DV Role Mapping

### 1.1 Why One Cohesive Flagship Project Beats Fragmented Mini-Projects
For Apple's Cellular Baseband DV role (`200697482`), splitting 3GPP physical layer blocks, C/C++ modeling, UVM, SVA, Python automation, and LLM/MCP workflows across disconnected small repositories dilutes engineering depth. Building **one unified, multi-block SoC-style baseband subsystem (`nr_pdsch_tx_top`)** mirrors industrial Apple cellular modem verification directly:

| Apple Role `200697482` Requirement | How `5g-nr-phy-uvm-dv` Demonstrates It | Concrete Portfolio Proof |
| :--- | :--- | :--- |
| **4G/5G Cellular Physical Layer (3GPP)** | End-to-end 3GPP **TS 38.211 / TS 38.212** DL PDSCH TX chain (`CRC24A/16`, `Gold Sequence` scrambler with `N_c = 1600`, `QPSK`..`256-QAM` Gray mapper, `RE + DM-RS` pilot grid, configurable `64/128/256`-pt IFFT + Normal/Extended CP) | Bit-exact match to `numpy` 3GPP vectors + constellation / EVM plots (`EVM < 1%` on `256-QAM` vs. `TS 38.104` `3.5%` limit) |
| **C/C++ Reference Modeling for DV** | Modular **C++17** bit-accurate & `Q1.15` fixed-point behavioral model compiled both standalone and into the live SV testbench via **`DPI-C`** | Real-time cycle-free `nr_dpi_predictor` inside UVM scoreboard + AWGN/EVM/BER C++ Rx analyzer |
| **SystemVerilog & Reusable UVM 1.2** | Multi-agent **UVM 1.2** environment (`axi4l_agent` + **UVM RAL**, `axis_tx_agent`, `axis_rx_agent` with random backpressure, `nr_virtual_sequencer`, factory overrides, callbacks) | Full front-door/back-door RAL sweeps + constrained-random mixed-numerology packet traffic |
| **Constrained-Random, SVA & Coverage Closure** | `bind`-attached **SVA** (`axi4l_sva`, `axis_sva`, `nr_phy_sva`), QuestaSim **UCDB** functional cross-coverage & RTL code coverage, plus `` `ifdef BUG_* `` mutation campaign | `>= 98%` functional cross-coverage, `>= 95%` RTL code coverage, `100%` bug detection across 8–10 injected RTL bugs |
| **Bus / SoC Interface Verification** | Standard **AXI4-Lite** CSR control plane (`W1C` IRQ status, config shadows, error counters) + **AXI4-Stream** (`TVALID`/`TREADY`/`TLAST`/`TKEEP`) data plane with stall injection | Formal protocol proofs in **SymbiYosys** + full UVM handshake/stall stress |
| **Python Automation & LLM/MCP Workflows** | Python multi-seed regression orchestrator + UCDB coverage/fail analyzer + local **MCP (`stdio`/`JSON-RPC`) triage server** exposing UCDB holes, RTL bug summaries, and test logs | Automated regression dashboard, fail-bucket clustering, and structured LLM-assisted constraint closure |

---

## 2. Target 3GPP 5G NR PHY Subsystem (`nr_pdsch_tx_top`) & Verification Architecture

### 2.1 Baseband TX Datapath & Standard References

```mermaid
flowchart LR
    CSR["AXI4-Lite Slave<br/>nr_axi4l_csr<br/>(CTRL, CFG_SLOT, CFG_SCRAM,<br/>CFG_GRID, IRQ_EN/STAT W1C)"] -->|"Config + Soft Reset"| CTRL["Slot Scheduler &<br/>Stage Tap Mux"]

    TB["AXI4-Stream Slave<br/>s_axis_tb<br/>(TDATA[31:0], TKEEP,<br/>TVALID/TREADY, TLAST)"] --> CRC["1. CRC Gen<br/>nr_crc_gen<br/>CRC24A / CRC16<br/>(TS 38.212 Sec 5.1)"]

    CRC --> SCRAM["2. Gold Scrambler<br/>nr_gold_scrambler<br/>x1/x2 PN, Nc=1600<br/>(TS 38.211 Sec 5.2.1)"]
    SCRAM --> QAM["3. Gray QAM Mapper<br/>nr_qam_mapper<br/>QPSK / 16 / 64 / 256-QAM<br/>Q1.15 (TS 38.211 Sec 5.1)"]
    QAM --> RE["4. RE + DM-RS Mapper<br/>nr_re_dmrs_mapper<br/>PRB Alloc + Type-1 DM-RS<br/>(TS 38.211 Sec 7.4.1.1)"]
    RE --> IFFT["5. OFDM Modulator<br/>nr_ifft_cp<br/>64/128/256 Radix-2^2 SDF IFFT<br/>+ Normal/Extended CP (Sec 5.3)"]
    IFFT --> IQ["AXI4-Stream Master<br/>m_axis_iq<br/>{Q[15:0], I[15:0]} Q1.15<br/>+ irq_done_o / dbg_tap"]
```

#### Signal-Processing Specifications per Stage
1. **CRC Generator (`nr_crc_gen.sv`, TS 38.212 §5.1):** Byte-serial/word-parallel LFSR supporting **CRC24A** ($g_{24A}(D)$) for transport blocks (`<= 3824` bits / configurable length) and **CRC16** ($g_{16}(D)$) for short control/code-block segments, with programmable bypass and mid-packet reset guard.
2. **Gold Sequence Scrambler (`nr_gold_scrambler.sv`, TS 38.211 §5.2.1):** Length-31 dual $m$-sequence Gold generator (`x1(n+31) = (x1(n+3)+x1(n)) mod 2`, `x2(n+31) = (x2(n+3)+x2(n+2)+x2(n+1)+x2(n)) mod 2`, offset `N_c = 1600`). Hardware fast-forward engine computes `c(n)` seeded by `c_init = (RNTI << 15) + (q << 14) + n_ID` per slot/symbol boundary.
3. **Gray QAM Modulator (`nr_qam_mapper.sv`, TS 38.211 §5.1):** Bit-packed serializer + normalized **`Q1.15` signed fixed-point** LUT for **QPSK** ($1/\sqrt{2}$), **16-QAM** ($1/\sqrt{10}$), **64-QAM** ($1/\sqrt{42}$), and **256-QAM** ($1/\sqrt{170}$), preserving average unit power $E[|s|^2] \approx 1.0$.
4. **Resource Element & DM-RS Mapper (`nr_re_dmrs_mapper.sv`, TS 38.211 §7.4.1.1):** Maps modulated data symbols onto active subcarriers (`start_prb`, `num_prb` across `48` / `96` / `192` active subcarriers inside `64` / `128` / `256` FFT bins), zeroes DC & guard bands (`FFT_SHIFT` natural ordering), and multiplexes QPSK **Type-1 DM-RS** pilot sequences on configured OFDM symbols (`dmrs_sym_mask`).
5. **Radix-$2^2$ SDF IFFT + Cyclic Prefix Inserter (`nr_ifft_cp.sv`, TS 38.211 §5.3):** Parameterized streaming **64 / 128 / 256-point Radix-$2^2$ Single-Path Delay Feedback (SDF)** IFFT with bit-reversed output reorder RAM, convergent round/saturate scaling to **`Q1.15`**, and dual-mode **Normal CP** / **Extended CP** prepender supporting `m_axis_iq_tready` backpressure without sample drops.

### 2.2 Planned AXI4-Lite Register Map (`nr_axi4l_csr.sv`)

| Offset | Register | Access | Fields & Verification Behavior |
| :---: | :--- | :---: | :--- |
| `0x00` | `CTRL` | RW / SC | `[0]` `EN`, `[1]` `SOFT_RST` (self-clearing), `[2]` `START_SLOT` (pulse), `[5:3]` `DBG_TAP_SEL` (`0`: Out, `1`: CRC, `2`: Scram, `3`: QAM, `4`: RE Grid), `[6]` `LOOPBACK_BYPASS` |
| `0x04` | `CFG_SLOT` | RW | `[1:0]` `MOD_ORDER` (`0`: QPSK, `1`: 16-QAM, `2`: 64-QAM, `3`: 256-QAM), `[3:2]` `FFT_SIZE` (`0`: 64, `1`: 128, `2`: 256), `[4]` `CP_TYPE` (`0`: Normal, `1`: Extended), `[5]` `CRC_TYPE` (`0`: CRC24A, `1`: CRC16), `[6]` `CRC_BYPASS`, `[7]` `SCRAM_EN`, `[19:8]` `TB_LEN_BYTES` |
| `0x08` | `CFG_SCRAM` | RW | `[15:0]` `RNTI`, `[25:16]` `N_ID` (`0..1023`), `[26]` `CW_IDX` (`q`), `[31]` `SCRAM_REINIT_SYM` |
| `0x0C` | `CFG_GRID` | RW | `[7:0]` `START_RB`, `[15:8]` `NUM_RB`, `[23:16]` `NUM_SYMS` (`1..14`), `[31:24]` `DMRS_SYM_MASK` |
| `0x10` | `STATUS` | RO | `[0]` `BUSY`, `[1]` `DONE`, `[2]` `CRC_ACTIVE`, `[3]` `IFFT_ACTIVE`, `[11:4]` `CUR_SYM`, `[19:12]` `FIFO_LVL` |
| `0x14` | `IRQ_EN` | RW | `[0]` `SLOT_DONE_IE`, `[1]` `CFG_ERR_IE`, `[2]` `UNDERFLOW_IE`, `[3]` `OVERFLOW_IE` |
| `0x18` | `IRQ_STAT` | W1C | `[0]` `SLOT_DONE`, `[1]` `CFG_ERR` (illegal `NUM_RB`/FFT/len mismatch), `[2]` `UNDERFLOW`, `[3]` `OVERFLOW` |
| `0x1C` | `ERR_STAT` | RO / W1C | `[15:0]` Sticky error code flags (bad config latched when `START_SLOT` pulsed with invalid RB/TB length) |
| `0x20` | `PKT_CNT` | RO | `32`-bit completed OFDM slot counter (wraps/clears on `SOFT_RST`) |
| `0x24` | `PERF_CYC` | RO | `32`-bit active processing latency cycle counter for last slot (`START_SLOT` → `m_axis_iq` `TLAST`) |
| `0x28` | `VERSION` | RO | Constant IP ID `32'h3547_0100` (`"5G" v1.0`) for RAL smoke & backdoor checks |

### 2.3 Multi-Agent UVM 1.2 + C++17 DPI-C Testbench Architecture

```mermaid
flowchart TB
    subgraph Test["UVM Test & Virtual Sequence Layer"]
        VSEQ["nr_virtual_sequencer<br/>(Coordinates CSR RAL Config -> TB Data -> Backpressure)"]
    end

    subgraph Env["nr_phy_env (uvm_env)"]
        direction LR
        subgraph AXI_Agt["axi4l_agent (Active)"]
            RAL["nr_reg_block (UVM RAL)<br/>+ nr_reg_adapter<br/>Frontdoor & Backdoor"]
            AXID["axi4l_driver / mon"]
            RAL <--> AXID
        end
        subgraph TX_Agt["axis_tx_agent (Active)"]
            TXDM["axis_driver / mon<br/>TB Byte Stream + Bubbles"]
        end
        subgraph RX_Agt["axis_rx_agent (Active/Reactive)"]
            RXDM["axis_slv_driver (TREADY Stall/Jitter)<br/>+ axis_mon"]
        end
        PRED["nr_dpi_predictor<br/>(Imports C++17 3GPP Model via DPI-C)"]
        SB["nr_scoreboard<br/>(Bit-Exact Check: CRC/Scram/QAM/Grid<br/>+ Fixed-Pt Tolerance + C++ EVM Check)"]
        COV["nr_cov_collector<br/>(Covergroups: Mod x FFT x CP x RB<br/>x Stall x Error Corners)"]
    end

    SVA["bind SVAs<br/>axi4l_sva + axis_sva + nr_phy_sva"]
    DUT["DUT: nr_pdsch_tx_top<br/>(RTL or `ifdef BUG_* Mutant)"]
    CMOD["C++17 Golden Model (cmodel/)<br/>nr_crc / nr_scram / nr_qam / nr_re / nr_ifft_cp"]

    VSEQ --> RAL
    VSEQ --> TXDM
    VSEQ --> RXDM
    AXID <-->|"AXI4-Lite VIF"| DUT
    TXDM -->|"s_axis_tb VIF"| DUT
    DUT -->|"m_axis_iq VIF"| RXDM
    AXID --> PRED
    TXDM --> PRED
    PRED <-->|"SV DPI-C"| CMOD
    PRED --> SB
    RXDM --> SB
    AXID --> COV
    TXDM --> COV
    RXDM --> COV
    DUT -.->|"bind"| SVA
```

---

## 3. Software Toolchain & WSL-to-Windows QuestaSim Interop Strategy

### 3.1 Tool Selection & Why QuestaSim 2024.1 on Windows Is Key for Advanced UVM
Open-source simulators in WSL (`Verilator 5.054`, `Icarus Verilog 13.0`) excel at lint, C++ DPI-C functional bring-up, formal checks, and gate-level sims, **but lack full Accellera UVM 1.2 randomization (`std::randomize`, complex `constraint` solving, UVM RAL built-in sequences, and UCDB functional/code coverage merging)**. Because **Siemens QuestaSim 2024.1 (64-bit)** with `uvm-1.2` is installed on the Windows host (`C:\questasim64_2024.1\`), we adopt a clean hybrid workflow matching `projects/GemGPU/fpga/scripts/run_vivado_wsl.sh`:

| Tool | Environment | Role in `5g-nr-phy-uvm-dv` | Status / Storage Impact |
| :--- | :--- | :--- | :--- |
| **QuestaSim 2024.1 (`vlib`/`vlog`/`vopt`/`vsim`/`vcover`) + DPI-C** | Windows Host (invoked from WSL via `scripts/run_questa_wsl.sh`) | Full UVM 1.2 + RAL + Constrained-Random + SVA + C++17 DPI-C + UCDB multi-seed coverage closure | Installed on Windows (`C:\questasim64_2024.1\win64\`); stages cleanly in `D:\questa_work\nr_phy_dv` |
| **Verilator 5.054** | WSL (`.eda_tools/envs/dft/bin/verilator`) | Strict `--lint-only -Wall`, rapid RTL + C++17 DPI-C co-simulation for fast iteration without invoking Windows | Already installed (`0 B` extra) |
| **`g++` / `clang++` (C++17)** | WSL (`/usr/bin/g++`) + Questa MinGW/MSVC DPI | Standalone C++17 reference model unit tests, fixed-point EVM/BER sweeps, Linux DPI-C shared library | Already installed (`0 B` extra) |
| **Yosys 0.71+ & `yowasp-sby`** | WSL (`.eda_tools/envs/dft/bin/`) | Synthesis readiness audit + formal bounded/k-induction proofs of AXI4-Lite, AXI4-Stream skid buffers, and FIFO/FSM safety | Already installed (`0 B` extra) |
| **Python 3 + `numpy 2.2.6`, `matplotlib 3.10.9`, `pytest 9.2.0`** | WSL (`.eda_tools/envs/dft/bin/python3`) | 3GPP `numpy.fft` golden vector cross-check, regression runner, constellation/EVM plots, **LLM/MCP triage server** | Already installed (`914 GB` WSL free) |

### 3.2 WSL ↔ Windows QuestaSim Bridge (`scripts/run_questa_wsl.sh`)
Following the proven staging pattern in `projects/GemGPU/fpga/scripts/run_vivado_wsl.sh`:
1. Copies `rtl/`, `cmodel/`, `tb/`, and `sim/` into a fast local Windows NTFS scratch folder (`D:\questa_work\nr_phy_dv`) so QuestaSim never suffers slow `\\wsl.localhost` 9P file-system latency.
2. Compiles the C++17 reference model into a DPI-C DLL/shared object (via Questa's `vlog -dpiheader` + shipped MinGW `g++` or `-dpicpppath` / `gcc` bundled in QuestaSim 2024.1, falling back cleanly to `vsim -sv_lib` + MSVC/MinGW check verified in Phase 0).
3. Runs batch `vsim -c -do ...` (`+UVM_TESTNAME=... +UVM_VERBOSITY=... -sv_seed ... +define+BUG_*`), saves `*.ucdb`, merges multi-seed regressions with `vcover merge`, generates `code_coverage.txt` (`bcefst`) + `functional_coverage.txt` (`-cvg`), and copies all logs/reports/UCDB back into `build/questa/` and `reports/`.

---

## 4. Phased Implementation Roadmap (Phases 0–6)

### Phase 0: Toolchain Bridge Verification & Architecture Specifications
- **Deliverables:**
  - `scripts/run_questa_wsl.sh` — WSL-to-Windows QuestaSim 2024.1 batch wrapper (verifies `cmd.exe`, `vsim.exe`, `vlog.exe`, `vcover.exe`, `uvm-1.2`, and C++ DPI-C compiler on Windows).
  - `tb/smoke/` — Minimal 1-register + C++ DPI-C `dpi_add` + UVM 1.2 + UCDB smoke test verifying end-to-end compile, DPI-C call, UVM print, and coverage report round-trip from WSL.
  - `docs/nr_phy_spec.md` — Detailed 3GPP TS 38.211 / TS 38.212 fixed-point microarchitecture, CSR register map, AXI4-Lite/AXI4-Stream timing, and clock/reset specification.
  - `docs/dv_plan.md` — Complete Verification Plan mapping features, directed/constrained-random scenarios, UVM RAL checks, SVA assertions, functional covergroups, bug-injection list, and signoff exit criteria.
- **Phase 0 Exit Gate:**
  - Smoke UVM 1.2 + C++ DPI-C test compiles, executes under Windows QuestaSim from WSL, returns exit code `0`, and syncs a valid `.ucdb` + coverage text report into `build/questa/`.

### Phase 1: C++17 3GPP 5G NR PHY Golden Reference Model & Offline Algorithm Validation
- **Deliverables:**
  - Modular C++17 reference library (`cmodel/include/`, `cmodel/src/`):
    - `nr_crc.cpp` (`CRC24A`, `CRC16`, bit-accurate LFSR matching TS 38.212 §5.1).
    - `nr_scrambler.cpp` (Gold sequence `c(n)` with `N_c = 1600`, `c_init` parameterization).
    - `nr_modulator.cpp` (`QPSK`, `16-QAM`, `64-QAM`, `256-QAM` float + bit-accurate `Q1.15` fixed-point Gray LUTs).
    - `nr_re_mapper.cpp` (`START_RB`, `NUM_RB`, guard/DC nulling, Type-1 DM-RS pilot insertion).
    - `nr_ifft_cp.cpp` (bit-accurate `Q1.15` Radix-$2^2$ SDF IFFT model + double-precision floating-point IFFT model + Normal/Extended CP insertion).
    - `nr_rx_analyzer.cpp` (AWGN channel injector, CP removal, FFT demodulator, Type-1 DM-RS LS channel estimation/equalization, hard/soft demapper, uncoded BER & `% EVM_rms` computation).
    - `nr_dpi.cpp` + `nr_dpi.h` (`extern "C"` SV DPI-C API: `nr_dpi_reset()`, `nr_dpi_predict_slot()`, `nr_dpi_get_stage_len()`, `nr_dpi_get_stage_word()`, `nr_dpi_eval_evm()`).
  - `scripts/gen_3gpp_vectors.py` — Independent Python + `numpy.fft` 3GPP golden cross-check generator & fixed-point quantization sweep (`Q1.11` vs `Q1.13` vs `Q1.15` SQNR/EVM).
  - `cmodel/tests/test_cmodel.cpp` — Standalone C++ test suite compiled with `g++ -std=c++17 -Wall -Wextra -Werror`.
- **Phase 1 Exit Gate:**
  - 100% bit-exact agreement between C++17 model and Python `numpy` across all 4 modulation orders × 3 FFT sizes × 2 CP modes (`CRC`, scrambler, QAM symbols, RE grid).
  - `Q1.15` fixed-point TX → floating-point RX loopback **EVM < 1.0%** on `256-QAM` (well under TS 38.104 `3.5%` ceiling) and clean AWGN waterfall BER verification.

### Phase 2: Synthesizable SystemVerilog RTL (`nr_pdsch_tx_top`) & WSL Pre-UVM Verification
- **Deliverables:**
  - `rtl/pkg/nr_phy_pkg.sv` — Shared packed structs, enums (`mod_order_e`, `fft_size_e`, `cp_type_e`), and fixed-point typedefs.
  - `rtl/csr/nr_axi4l_csr.sv` — Full AXI4-Lite slave with `W1C` IRQ flags, illegal-configuration sticky detector (`CFG_ERR`), and performance/packet counters.
  - `rtl/phy/nr_crc_gen.sv`, `rtl/phy/nr_gold_scrambler.sv`, `rtl/phy/nr_qam_mapper.sv`, `rtl/phy/nr_re_dmrs_mapper.sv`, `rtl/phy/nr_ifft_cp.sv` (64/128/256 Radix-$2^2$ SDF IFFT + reorder + CP + skid buffer), and `rtl/top/nr_pdsch_tx_top.sv` (including `dbg_tap` MUX to observe intermediate CRC/Scrambler/QAM/RE stages in RTL vs. C++!).
  - `formal/axi4l_skid.sby` — SymbiYosys formal verification of AXI4-Stream skid buffer (`no data drop`, `no duplication`, `TVALID stability under stall`) and AXI4-Lite response rules.
  - `tb/verilator/tb_dpi_smoke.sv` + `sim_main.cpp` — Fast WSL Verilator + C++17 DPI-C directed loopback tests per block + full TX chain.
- **Phase 2 Exit Gate:**
  - Zero `Verilator --lint-only -Wall` warnings across all RTL modules.
  - `Yosys` elaboration/synthesis check passes cleanly (`check -assert`, zero unintended latches).
  - `yowasp-sby` formal proofs pass (`BMC` + `k-induction` prove).
  - Verilator + C++17 DPI-C tests pass across QPSK/16/64/256-QAM and 64/128/256-pt FFT with active `m_axis_iq_tready` backpressure.

### Phase 3: Multi-Agent Reusable UVM 1.2 + RAL + DPI-C Testbench (QuestaSim)
- **Deliverables:**
  - `tb/sva/` (`axi4l_sva.sv`, `axis_sva.sv`, `nr_phy_sva.sv`) bound via `bind` onto DUT interfaces/modules (checking AXI4-Lite `VALID/READY` stability, AXI4-Stream `TDATA`/`TLAST` hold on stall, `CRC_ERR` latching, `BUSY`↔`START_SLOT` handshake, and no X/Z on active outputs).
  - `tb/uvm/agents/axi4l_agent/` — Parameterized AXI4-Lite UVCs (config, seq_item, driver, monitor, sequencer) + **`nr_reg_block` UVM RAL model** (`nr_reg_adapter`, front-door & HDL back-door paths).
  - `tb/uvm/agents/axis_agent/` — Dual-role AXI4-Stream UVC configurable as active master (`axis_tx_agent`, injects inter-beat idle bubbles) or reactive slave (`axis_rx_agent`, drives configurable `TREADY` stall duty/burst patterns).
  - `tb/uvm/env/` — `nr_dpi_predictor.sv` (calls `cmodel` DPI-C functions on observed slot trigger), `nr_scoreboard.sv` (verifies stage-tap bit-exact match + `Q1.15` tolerance check + C++ RX EVM metric), `nr_cov_collector.sv` (protocol + DSP corner covergroups), `nr_virtual_sequencer.sv`, and factory-configurable `nr_phy_env.sv`.
  - `tb/uvm/tests/` — Layered sequence & test suite:
    - `nr_ral_test` (`uvm_reg_hw_reset_seq`, `uvm_reg_bit_bash_seq`, `uvm_reg_access_seq` front-door + back-door)
    - `nr_directed_phy_test` (canonical 3GPP profiles + stage-tap bypass checks)
    - `nr_rand_stress_test` (constrained-random mixed numerology + aggressive `TREADY` backpressure + mid-slot `SOFT_RST` recovery)
    - `nr_error_corner_test` (zero/over-limit PRB allocation, illegal `TB_LEN`, underflow/overflow `IRQ_STAT` W1C, and `uvm_callback` error injection)
- **Phase 3 Exit Gate:**
  - All UVM test classes compile and pass (`UVM_ERROR == 0`, `UVM_FATAL == 0`, zero SVA violations) under QuestaSim 2024.1 from WSL.

### Phase 4: Coverage-Driven Verification (CDV) Closure & Bug-Injection Mutation Audit
- **Deliverables:**
  - Multi-seed QuestaSim regression sweep merging per-test UCDB files via `vcover merge` (`build/questa/merged.ucdb`).
  - Targeted constraint tuning & directional corner tests closing coverage holes in `nr_cov_collector` (e.g., max-RB `256-QAM` under 90% downstream stall, `N_c=1600` wrap boundary, all `W1C` IRQ bits).
  - `8–10` selectable `` `ifdef BUG_* `` RTL mutation hooks across the baseband blocks (e.g., `BUG_CRC_POLY`, `BUG_SCRAM_NC_OFF1`, `BUG_QAM256_SCALE`, `BUG_IFFT_CONJ`, `BUG_CP_DROP1`, `BUG_AXIS_STALL_DUP`, `BUG_CSR_W1C_STICKY`, `BUG_DMRS_POS`) executed via automated mutation regression.
- **Phase 4 Exit Gate:**
  - **Functional Cross-Coverage >= 98%** and **RTL Code Coverage >= 95%** (statement/branch/FSM/toggle) reported in `reports/coverage_closure.md`.
  - **100% Mutation Detection Rate** (`N/N` `` `ifdef BUG_* `` runs cleanly caught by SVA or DPI-C UVM scoreboard!).

### Phase 5: Python Regression Automation & LLM/MCP Verification Triage Toolkit
- **Deliverables:**
  - `scripts/run_regression.py` — Parallel/batch Python test runner driving Verilator + QuestaSim multi-seed sweeps + UCDB merge + pass/fail/coverage summary JSON/MD (`reports/regression_summary.json`).
  - `scripts/dv_ai_triage.py` — Automated verification triage engine parsing `vsim`/SVA/scoreboard logs + UCDB coverage misses into normalized failure signatures (clustering multi-seed fails by root cause: RTL datapath diff, SVA handshake fail, RAL mismatch, config error).
  - `scripts/dv_mcp_server.py` + `tests/test_triage_mcp.py` — Lightweight **Model Context Protocol (`MCP`, stdio JSON-RPC)** server exposing structured tools (`get_regression_status`, `list_coverage_holes`, `inspect_failure_cluster`, `suggest_uvm_constraints`, `run_single_test_seed`) validated by `pytest` so an LLM/coding agent can inspect QuestaSim UCDB holes and pinpoint failures programmatically.
- **Phase 5 Exit Gate:**
  - `pytest tests/test_triage_mcp.py` passes `100%`, demonstrating automated failure bucketing on mutated bug logs + UCDB coverage hole JSON extraction over MCP.

### Phase 6: Synthesis PPA Snapshot, RF/DSP Plots, GitHub Publication & Apple CV Update
- **Deliverables:**
  - `flow/` — `Yosys` `IHP SG13G2 130nm` ASIC stdcell area estimate + `synth_xilinx -family xc7` FPGA LUT/FF/DSP48/BRAM estimate for `nr_pdsch_tx_top` (purely as a compact PPA reference snapshot alongside verification metrics).
  - `scripts/plot_dv_results.py` — Generates `docs/figures/nr_constellations_evm.png` (`QPSK`/`16`/`64`/`256-QAM` RTL vs. C++ overlay + EVM/BER curve) and `docs/figures/dv_coverage_mutation.png` (coverage closure + bug detection matrix).
  - `reports/signoff_report.md` & polished `README.md` (with Mermaid diagrams, plots, and reproducible QuestaSim + WSL commands).
  - Push standalone GitHub repository (`MoonisAmir10/5g-nr-phy-uvm-dv`) and cross-link in `MoonisAmir10/README.md`, then produce tailored Apple Cellular Baseband DV CV & Cover Letter (`max 2 pages` CV / `1 page` cover letter).

---

## 5. Planned Repository Structure

```text
projects/5g-nr-phy-uvm-dv/
├── implementation_plan.md
├── Makefile                     # Unified WSL + Windows QuestaSim automation DAG
├── .gitignore
├── rtl/
│   ├── pkg/nr_phy_pkg.sv        # 3GPP PHY enums, Q1.15 types & parameter defs
│   ├── csr/nr_axi4l_csr.sv      # AXI4-Lite slave register file + W1C IRQs + PMU counters
│   ├── phy/
│   │   ├── nr_crc_gen.sv        # CRC24A / CRC16 (TS 38.212 Sec 5.1)
│   │   ├── nr_gold_scrambler.sv # Gold sequence scrambler (TS 38.211 Sec 5.2.1, Nc=1600)
│   │   ├── nr_qam_mapper.sv     # QPSK / 16 / 64 / 256-QAM Q1.15 Gray mapper
│   │   ├── nr_re_dmrs_mapper.sv # PRB subcarrier + Type-1 DM-RS pilot mapper
│   │   └── nr_ifft_cp.sv        # 64/128/256-pt Radix-2^2 SDF IFFT + Normal/Ext CP
│   └── top/nr_pdsch_tx_top.sv   # Integrated AXI4-L + AXI4-S TX top + debug stage taps
├── cmodel/
│   ├── include/nr_phy_model.hpp # C++17 3GPP reference classes & Q1.15 helpers
│   ├── src/                     # Bit-accurate CRC, Gold, QAM, RE, SDF-IFFT, Rx EVM & DPI-C
│   └── tests/test_cmodel.cpp    # Standalone C++17 unit tests & AWGN BER/EVM sweeps
├── tb/
│   ├── smoke/                   # Phase 0 QuestaSim + UVM 1.2 + DPI-C + UCDB smoke test
│   ├── sva/                     # Bind-attached AXI4-Lite, AXI4-Stream & NR PHY assertions
│   ├── verilator/               # Fast WSL DPI-C bring-up & regression harness
│   └── uvm/                     # Multi-agent UVM 1.2 + RAL + DPI-C predictor + SB + CGs
├── formal/                      # SymbiYosys (.sby) formal proofs for AXI4-S/L handshakes
├── sim/                         # QuestaSim .do files, filelists, UCDB merge scripts
├── scripts/                     # WSL-Questa bridge, 3GPP numpy golden gen, regression, MCP/AI triage
├── tests/                       # pytest suite for Python vectors & MCP triage server
├── docs/                        # nr_phy_spec.md, dv_plan.md & figures/*.png
└── reports/                     # Coverage closure, mutation audit, regression & signoff reports
```

---

## 6. Execution Status Log

### Phase 0: Toolchain Bridge & Specifications — **COMPLETED**
- Verified WSL companion flow (`make smoke-wsl`): `Verilator 5.054` zero-warning `--lint-only -Wall`, `Yosys` elaboration/synthesis check (`check -assert`), and C++17 DPI-C simulation (`64/64` vectors passed cleanly).
- Verified WSL↔Windows QuestaSim 2024.1 bridge (`scripts/run_questa_wsl.sh`, `make smoke-questa`) staging on `D:\questa_work\nr_phy_dv` (`310 GB` free), compiling C++17 `smoke_dpi.dll` via `C:\Strawberry\c\bin\g++.exe` (`MinGW-W64 13.1.0`), linking `C:/questasim64_2024.1/uvm-1.2`, and running `smoke_uvm_test` (`UVM_ERROR=0`, `UVM_FATAL=0`, `64/64` checks).
- Verified UCDB coverage export (`onfinish stop` + `vcover report`): `smoke_dut` Statement `100.00%` (`10/10`), Branch `100.00%` (`6/6`), Condition `100.00%` (`1/1`), Toggle `98.59%` (`140/142`), `smoke_if` SVA `100.00%` (`1/1`), and `cg_smoke` Functional Covergroup `100.00%` (`17/17` bins).
- Authored [`docs/nr_phy_spec.md`](docs/nr_phy_spec.md) and [`docs/dv_plan.md`](docs/dv_plan.md).

### Phase 1: C++17 3GPP 5G NR PHY Reference Model & DPI-C Bridge — **COMPLETED**
- Implemented modular C++17 reference model (`cmodel/include/nr_phy_model.hpp`, `cmodel/include/nr_dpi.h`, `cmodel/src/nr_{crc,scrambler,modulator,re_mapper,ifft_cp,rx_analyzer,dpi}.cpp`) compiling warning-free under `-std=c++17 -O2 -Wall -Wextra -Werror`.
- Verified `make test-cmodel`:
  - `build/test_cmodel` passed all 6 test suites (`CRC24A/16` + 1-bit error detect, `100`-seed Gold GF(2) `M^1600` equivalence, QPSK/16/64/256-QAM unity power + `Q2.14` quantization, `48` TX/RX loopback combos at `0` clips / `max_EVM=0.0193%` / `min_SQNR=73.08 dB`, AWGN BER sweep `QPSK@12dB..256QAM@30dB`, and `nr_dpi_*` checks).
  - Independent Python `numpy.fft` cross-validator (`scripts/gen_3gpp_vectors.py` & `pytest tests/test_cmodel_3gpp.py`, `2/2 passed`) verified **100% bit-exact Stages 1–4** across `24/24` `(mod × fft × cp)` configurations with `max_EVM=0.0203%`, `min_SQNR=72.81 dB`, and `0` saturation clips ([`reports/phase1_cmodel_metrics.md`](reports/phase1_cmodel_metrics.md)).
- Verified `make smoke-questa-cmodel`: compiled all 7 C++17 modules into Windows `nr_dpi.dll` via `MinGW-W64 g++.exe 13.1.0` and passed `cmodel_dpi_smoke_test` inside Windows QuestaSim 2024.1 UVM 1.2 (`256-QAM FFT256`, `550` IQ samples, `EVM=0.0185%`, `SQNR=73.79 dB`, `UVM_ERROR=0`, `UVM_FATAL=0`).

### Phase 2: Synthesizable SystemVerilog RTL, Formal Proofs & Verilator Co-Sim — **COMPLETED**
- Implemented full synthesizable `nr_pdsch_tx_top` RTL in SystemVerilog (`rtl/pkg/nr_phy_pkg.sv`, `rtl/common/axis_skid_buf.sv`, `rtl/csr/nr_axi4l_csr.sv`, `rtl/phy/nr_{crc_gen,gold_scrambler,qam_mapper,re_dmrs_mapper,ifft_cp}.sv`, `rtl/top/nr_pdsch_tx_top.sv`) including all 10 `\`ifdef BUG_*` mutation hooks (`BUG_CRC_POLY`, `BUG_SCRAM_NC_OFF1`, `BUG_SCRAM_CINIT`, `BUG_QAM256_SCALE`, `BUG_DMRS_POS`, `BUG_IFFT_CONJ`, `BUG_IFFT_OVF_WRAP`, `BUG_CP_DROP1`, `BUG_AXIS_STALL_DUP`, `BUG_CSR_W1C_STICKY`).
- Verified `make lint-rtl` (`Verilator 5.054 --lint-only -Wall`): 0 errors, 0 warnings.
- Verified `make synth-rtl` (`Yosys 0.71+` `read_slang` + `hierarchy -check -top nr_pdsch_tx_top; proc; opt; fsm; opt; memory -nomap; opt; check -assert; stat`): 0 errors, clean `$mem_v2` inference and assertion check.
- Verified `make formal-rtl` (`yowasp-sby` / `abc bmc3`):
  - `formal/axis_skid.sby` (`depth 24`): `PASS (rc=0)`; confirmed non-vacuous `FAIL (rc=2)` under `-D BUG_AXIS_STALL_DUP`.
  - `formal/axi4l_csr.sby` (`depth 20`): `PASS (rc=0)`; confirmed non-vacuous `FAIL (rc=2)` under `-D BUG_CSR_W1C_STICKY`.
- Verified `make test-rtl-verilator` (`Verilator 5.054` + C++17 DPI-C `cmodel`): `PKT_CNT=33`, `fail_cnt=0`, `$finish at 1ms` in `0.239s` walltime across Suite A (CSR defaults, skewed AXI4-Lite writes, `ERR_STAT`, W1C), Suite B (`DBG_TAP_SEL=0..4` bit-exact isolation), Suite C (all 24 PHY modes with random AXI-Stream backpressure, 0 word/TUSER mismatches, unclipped max `EVM=0.0219%`, clipped `m16` `EVM=2.1478%` matching C++ reference), and Suite D (`LOOPBACK_BYPASS`, `UNDERFLOW`, `OVERFLOW`, and mid-slot `SOFT_RST` recovery).

### Phase 3: Multi-Agent UVM 1.2 + RAL + Bind SVA + DPI-C Testbench (QuestaSim) — **COMPLETED**
- Added unmapped AXI4-Lite `SLVERR` (`2'b10`) support (`addr[7:2] > 6'h0A`) in `rtl/csr/nr_axi4l_csr.sv` and re-verified `make lint-rtl synth-rtl formal-rtl` cleanly (exit `0`).
- Built bind-attached SVA suite (`tb/sva/{axi4l_sva,axis_sva,nr_phy_sva,nr_sva_bind}.sv`), protocol interfaces (`tb/uvm/if/{axi4l_if,axis_if,nr_misc_if}.sv` using `wire` resolved nets and explicit `.MST`/`.SLV`/`.MON` modports), reusable `axi4l_agent` + dual-role `axis_agent` (with `uvm_callback` error injection & monitor `flush()`), UVM RAL (`tb/uvm/ral/nr_reg_model.sv`, `nr_reg_adapter.sv`, `u_csr` HDL backdoor), DPI-C predictor/scoreboard/coverage (`tb/uvm/env/*`), virtual sequences/tests (`tb/uvm/seq/nr_vseqs.sv`, `tb/uvm/tests/nr_tests.sv`), and Windows QuestaSim batch runners (`scripts/run_questa_wsl.sh`, `sim/run_uvm.do`, `sim/run_phase3_suite.do`).
- Verified `make phase3` on Windows QuestaSim 2024.1 (`0` compile errors/warnings, `0` SVA errors):
  - `nr_ral_test`: `UVM_ERROR=0`, `UVM_FATAL=0`, `UVM_WARNING=0` (`hw_reset`, `bit_bash`, `reg_access` frontdoor+backdoor, partial `WSTRB`, `0x40`/`0x44` `SLVERR`, `IRQ_EN`/`W1C`).
  - `nr_directed_phy_test`: `30/30` slots verified bit-exact (`max unclipped EVM=0.0204%`), `UVM_ERROR=0`, `UVM_FATAL=0`.
  - `nr_rand_stress_test`: `25/25` slots verified bit-exact (`max unclipped EVM=0.0221%`) + mid-slot `SOFT_RST` recovery, `UVM_ERROR=0`, `UVM_FATAL=0`.
  - `nr_error_corner_test`: `4/4` slots verified bit-exact (`max unclipped EVM=0.0185%`), all `CFG_ERR`, busy-start, callback `UNDERFLOW`/`OVERFLOW`, and recovery checks passed (`UVM_ERROR=0`, `UVM_FATAL=0`).
  - Merged `build/questa/phase3/phase3_merged.ucdb` (`phase3_cov_summary.txt`): Functional Covergroups `100.00%` (`82/82` bins across 23 coverpoints/crosses), FSM States `100.00%` (`13/13`), Directives `100.00%` (`6/6`), Expressions `86.27%`, Statements `63.15%`, Toggles `89.89%`, Assertions `75.00%` (`15/20`), Total filtered `74.63%`.

### Phase 4: Multi-Seed CDV Closure & 10-Mutation Audit — **COMPLETED**
- Isolated RTL code coverage (`+cover=bcefst` strictly on RTL `vlog`, keeping UVM TB classes uninstrumented in `vopt`) across a 7-run merged QuestaSim 2024.1 regression (`sim/run_phase4_cdv.do`: `nr_ral_test`, `nr_directed_phy_test`, `nr_cdv_closure_test`, `nr_error_corner_test`, and seeds `101/202/303` of `nr_rand_stress_test` with `+NUM_SLOTS=20`).
- Extended stimulus & protocol hardening:
  - Added AXI4-Lite W-before-AW ordering and `BREADY`/`RREADY` backpressure delays (`tb/uvm/agents/axi4l_agent/{axi4l_seq_item.sv,axi4l_driver.sv}`), bursty downstream AXI-Stream backpressure (`stall_profile == 3` in `tb/uvm/agents/axis_agent/axis_driver.sv`), and `nr_cdv_closure_vseq` / `nr_cdv_closure_test` covering 14-symbol slots, positive/negative IFFT saturation corners, unaligned tail byte taps under backpressure, staggered mid-slot `SOFT_RST` resets, and empty `TKEEP=0, TLAST=1` recovery.
  - Hardened `tb/sva/axis_sva.sv` to sample synchronous `clear_i` (`soft_rst_pulse`) cleanly on `p_axis_hold_on_stall`, `c_axis_stall`, and `c_axis_tlast`, eliminating false Observed-region SVA failures on single-cycle synchronous `SOFT_RST` during active backpressure.
  - Added auditable structural waivers in [`sim/phase4_exclusions.do`](sim/phase4_exclusions.do) (`-reason EUR`, 10 items across `axis_skid_buf`, `nr_ifft_cp`, and `nr_re_dmrs_mapper` for CSR-gated `start_slot_i` while busy, non-zero 3GPP `cp_len_w`, and `!skid_valid` invariants), preserving raw metrics alongside signed-off results.
- Verified `make phase4-cdv` (`0` UVM/SVA errors across all 7 runs) -> [`reports/coverage_closure.md`](reports/coverage_closure.md):
  - **Signed-off `u_dut` RTL Coverage:** **95.09%** average (`92.16%` raw): Statements **99.31%** (`576/580`), Branches **98.30%** (`290/295`), Expressions **94.32%** (`133/141`), Conditions **90.55%** (`115/127`), FSM States **100.00%** (`13/13`), FSM Transitions **92.00%** (`23/25`), Toggles **91.17%** (`5714/6267`).
  - **Functional Covergroup Bins (`cg_phy_slot`, `cg_csr_err`):** **100.00%** (`82/82`), SVA Assertions: **85.00%** (`17/20`, `0` failures).
- Verified `make phase4-mut` (`scripts/run_mutation_audit.sh`) and `scripts/parse_phase4_reports.py` (exit `0`) -> [`reports/mutation_audit.md`](reports/mutation_audit.md): **10 / 10 (100.0%)** injected RTL `\`ifdef BUG_*` defects detected (`BUG_CRC_POLY`, `BUG_SCRAM_NC_OFF1`, `BUG_SCRAM_CINIT`, `BUG_QAM256_SCALE`, `BUG_DMRS_POS`, `BUG_IFFT_CONJ`, `BUG_IFFT_OVF_WRAP`, `BUG_CP_DROP1`, `BUG_AXIS_STALL_DUP`, `BUG_CSR_W1C_STICKY`).

### Phase 5: Python Regression Automation & LLM/MCP Verification Triage Toolkit — **COMPLETED**
- Built [`scripts/run_regression.py`](scripts/run_regression.py) supporting `collect`, `verilator`, `questa` (with allowlisted test/seed CLI & `--dry-run` validation), and `full` modes, generating [`reports/regression_summary.json`](reports/regression_summary.json) (`overall_status=PASS`, `7/7` QuestaSim CDV runs passed, `104` total verified slots, `95.09%` signed-off RTL / `100.00%` `82/82` functional coverage, `10/10` mutations caught).
- Built [`scripts/dv_ai_triage.py`](scripts/dv_ai_triage.py) parsing simulation logs (`UVM_ERROR`, `UVM_FATAL`, SVA errors) into normalized root-cause clusters (`13` clusters spanning all `10` mutation logs across `RTL_DATAPATH_{CRC,SCRAM,QAM,RE_DMRS,IFFT_IQ}`, `EVM_CONSTELLATION_MISMATCH`, `PHY_PROTOCOL_SVA`, `RAL_CSR_MISMATCH`, `TIMEOUT_OR_FATAL`, `SB_SLOT_FAIL`) and mining coverage holes (`18` RTL/SVA items below `95.0%` or zero-pass SVA, `0` functional misses) with targeted UVM constraint suggestions into [`reports/triage_report.md`](reports/triage_report.md) and [`reports/triage_summary.json`](reports/triage_summary.json).
- Built stdio JSON-RPC 2.0 MCP server [`scripts/dv_mcp_server.py`](scripts/dv_mcp_server.py) (`protocolVersion="2024-11-05"`) exposing `get_regression_status`, `list_coverage_holes`, `inspect_failure_cluster`, `suggest_uvm_constraints`, and `run_single_test_seed`.
- Verified `make phase5` (exit `0`) and full `pytest` suite (`tests/test_triage_mcp.py` `5/5` passed; combined `tests/` `7/7` passed in `0.55s` alongside `test_cmodel_3gpp.py`).

### Phase 6: PPA Snapshot, RF/DSP Plots, Signoff Documentation & Portfolio Deliverables — **COMPLETED**
- Generated pre-layout synthesis PPA snapshot (`flow/synth_ppa.sh`, `flow/parse_ppa.py` -> [`reports/ppa_snapshot.md`](reports/ppa_snapshot.md)):
  - **IHP `SG13G2` 130nm (`1.20V, 25°C`, `memory -nomap`):** `36,517` stdcells (`870` FFs), `386,726.58 um²` (`0.38673 mm²` / `53,286 GE`) + `9` unmapped `$mem_v2` arrays.
  - **Xilinx 7-Series (`xc7`):** `5,419` 6-LUTs, `870` FFs, `49` `DSP48E1`, `9` `$mem_v2` arrays, `632` `CARRY4`, `183` I/O buffers.
- Generated live-model RF/DSP & DV closure figures (`scripts/plot_dv_results.py`): [`docs/figures/nr_constellations_evm.png`](docs/figures/nr_constellations_evm.png) (`QPSK`..`256-QAM` `Q2.14` TX->RX constellations + AWGN SER waterfall) and [`docs/figures/dv_coverage_mutation.png`](docs/figures/dv_coverage_mutation.png) (`95.09%` RTL / `100.00%` functional / `10/10` mutations), visually inspected.
- Authored unified [`reports/signoff_report.md`](reports/signoff_report.md) and polished [`README.md`](README.md); added `ppa-snapshot`, `plots`, and `phase6` targets in [`Makefile`](Makefile) and verified `make phase6` cleanly (exit `0`).
- Initialized standalone git repo (`main` branch, `origin git@github.com:MoonisAmir10/5g-nr-phy-uvm-dv.git`), updated `MoonisAmir10/README.md`, and compiled tailored Apple Cellular Baseband DV Engineer (`200697482`) 2-page CV + 1-page cover letter PDFs.



