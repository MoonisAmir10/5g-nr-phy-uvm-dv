# 3GPP 5G NR PDSCH Baseband Transmitter (`nr_pdsch_tx_top`) — Hardware & Interface Specification

> **Disclaimer:** This work was created by Gemini 4 Neon.

> **References:** 3GPP TS 38.211 (Physical channels and modulation), TS 38.212 (Multiplexing and channel coding), TS 38.104 (Base station EVM bounds), ARM AMBA AXI4-Lite & AXI4-Stream Protocols.

---

## 1. Subsystem Overview & Architecture

`nr_pdsch_tx_top` implements a configurable single-layer 5G NR Downlink Shared Channel (PDSCH) baseband transmit pipeline targeting 64/128/256-subcarrier OFDM symbols. It accepts byte-aligned Transport Block (TB) payloads over an `AXI4-Stream` slave interface (`s_axis_tb`), configures slot numerology and scrambling state via an `AXI4-Lite` CSR interface (`s_axil`), and emits `Q1.15` fixed-point baseband I/Q samples (`{Q[15:0], I[15:0]}`) over an `AXI4-Stream` master interface (`m_axis_iq`).

A muxed debug stage-tap (`CTRL.DBG_TAP_SEL`) allows RTL vs. C++17 DPI-C bit-exact comparison at every intermediate boundary without disturbing timing closure on the primary datapath.

---

## 2. 3GPP TS 38.211 / TS 38.212 DSP Pipeline Specifications

### 2.1 Stage 1 — Transport Block CRC Generator (`nr_crc_gen.sv`, TS 38.212 §5.1)
- **Supported Polynomials:**
  - **CRC24A** (default, $L=24$): $g_{\text{CRC24A}}(D) = D^{24} + D^{23} + D^{18} + D^{17} + D^{14} + D^{11} + D^{10} + D^7 + D^6 + D^5 + D^4 + D^3 + D + 1$ (`0x1864CFB`).
  - **CRC16** ($L=16$): $g_{\text{CRC16}}(D) = D^{16} + D^{12} + D^5 + 1$ (`0x11021`).
- **Bit Ordering:** MSB-first per byte of input TB payload (`b_0, b_1, ..., b_{B-1}`), followed by MSB-first parity bits `p_0 .. p_{L-1}`.
- **Modes:** Bypassable via `CFG_SLOT.CRC_BYPASS`. Supports arbitrary byte length `TB_LEN_BYTES` (`1 .. 2048`).

### 2.2 Stage 2 — Physical Channel Scrambler (`nr_gold_scrambler.sv`, TS 38.211 §5.2.1 & §7.3.1.1)
- **Length-31 Gold Sequence:**
  $$x_1(n + 31) = \bigl(x_1(n + 3) + x_1(n)\bigr) \bmod 2, \quad x_1(0) = 1,\; x_1(1..30) = 0$$
  $$x_2(n + 31) = \bigl(x_2(n + 3) + x_2(n + 2) + x_2(n + 1) + x_2(n)\bigr) \bmod 2$$
  $$c(n) = \bigl(x_1(n + N_c) + x_2(n + N_c)\bigr) \bmod 2, \quad N_c = 1600$$
- **Seed (`c_init`):**
  $$c_{\text{init}} = n_{\text{RNTI}} \cdot 2^{15} + q \cdot 2^{14} + n_{\text{ID}}$$
  where `RNTI = CFG_SCRAM[15:0]`, `n_ID = CFG_SCRAM[25:16]`, and codeword index `q = CFG_SCRAM[26]`.
- **Bypass:** Controllable via `CFG_SLOT.SCRAM_EN` (`0` passes unscrambled bitstream cleanly). Optional per-symbol re-init via `CFG_SCRAM.SCRAM_REINIT_SYM`.

### 2.3 Stage 3 — Gray-Coded QAM Constellation Mapper (`nr_qam_mapper.sv`, TS 38.211 §5.1)
Bits are packed into $Q_m \in \{2, 4, 6, 8\}$ bits per symbol (`QPSK`, `16-QAM`, `64-QAM`, `256-QAM`, zero-padded at TB end if needed) and mapped to **signed `Q1.15` fixed-point I/Q** (`1.0` nominal unit-average constellation power represented as `16'sh4000` with 1 integer sign + 1 headroom bit + 14 fractional bits (`Q2.14` / normalized `Q1.15` scaled to `0.5 * 32768 = 16384` so peak `256-QAM` corners `±15/sqrt(170)` avoid overflow), OR unit scale `16'sh7FFF` with saturation guard; exact scale locked uniformly across C++17 & RTL in Phase 1).

| `MOD_ORDER` | Modulation | $Q_m$ (bits/sym) | Power Norm Factor | Integer PAM Levels |
| :---: | :--- | :---: | :---: | :--- |
| `2'd0` | **QPSK** | 2 | $1 / \sqrt{2}$ | $\{\pm 1\}$ |
| `2'd1` | **16-QAM** | 4 | $1 / \sqrt{10}$ | $\{\pm 1, \pm 3\}$ |
| `2'd2` | **64-QAM** | 6 | $1 / \sqrt{42}$ | $\{\pm 1, \pm 3, \pm 5, \pm 7\}$ |
| `2'd3` | **256-QAM** | 8 | $1 / \sqrt{170}$ | $\{\pm 1, \pm 3, \pm 5, \pm 7, \pm 9, \pm 11, \pm 13, \pm 15\}$ |

*(Gray mapping obeys exact TS 38.211 §5.1.3–§5.1.6 equations: e.g., $d(i) = \frac{1}{\sqrt{2}}[(1-2b(2i)) + j(1-2b(2i+1))]$ for QPSK and nested Gray trees for 16/64/256-QAM.)*

### 2.4 Stage 4 — Resource Element & Type-1 DM-RS Pilot Mapper (`nr_re_dmrs_mapper.sv`, TS 38.211 §7.4.1.1)
- **Active Resource Grid Geometry per `FFT_SIZE`:**

| `FFT_SIZE` | $N_{\text{FFT}}$ | Max Active PRBs ($N_{\text{RB,max}}$) | Max Active Subcarriers | Guard + DC Null Bins | Normal CP Lens (sym 0 / other) | Extended CP Len |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `2'd0` | **64** | `4` PRBs | `48` | `16` | `5` / `4` samples | `16` samples |
| `2'd1` | **128** | `8` PRBs | `96` | `32` | `10` / `9` samples | `32` samples |
| `2'd2` | **256** | `16` PRBs | `192` | `64` | `20` / `18` samples | `64` samples |

- **DM-RS Multiplexing:** On symbols where `CFG_GRID.DMRS_SYM_MASK[sym_idx] == 1'b1`, even subcarriers ($k \bmod 2 == 0$) carry Gold-derived Type-1 QPSK DM-RS pilots scaled by $\sqrt{2}$ (`CDM group 0`), while odd subcarriers carry PDSCH data or zero guard; non-DM-RS symbols carry PDSCH data across all `12 * NUM_RB` subcarriers starting at `START_RB`.

### 2.5 Stage 5 — Radix-$2^2$ SDF IFFT & Cyclic Prefix Inserter (`nr_ifft_cp.sv`, TS 38.211 §5.3)
- **IFFT Architecture:** Streaming pipelined Radix-$2^2$ Single-Path Delay Feedback (SDF) engine configurable at runtime for $N_{\text{FFT}} \in \{64, 128, 256\}$ (`3`, `3.5`, or `4` butterfly stages) with unitary $1/\sqrt{N_{\text{FFT}}}$ stage-by-stage convergent rounding and symmetric saturation clamping to 16-bit `Q1.15` signed I/Q.
- **Bit-Reversed Reorder & Cyclic Prefix Buffer:** Dual-bank symbol RAM collects natural/bit-reversed frequency-to-time outputs and reads out the last $N_{\text{CP}}$ samples followed by all $N_{\text{FFT}}$ samples cleanly across `m_axis_iq_tready` stalls.

---

## 3. External Interfaces & Protocol Contracts

### 3.1 Port Interfaces (`nr_pdsch_tx_top`)
- **Clocks & Reset:** `clk` (single synchronous domain, 250 MHz target timing), `rst_n` (active-low synchronous/async-asserted, synchronous-deasserted reset).
- **Control (`AXI4-Lite Slave` `s_axil_*`):** 32-bit `AWADDR/ARADDR` (byte-aligned, `7:0` decoded), `WDATA[31:0]`, `WSTRB[3:0]`, `RDATA[31:0]`, `BRESP/RRESP` (`OKAY = 2'b00`, `SLVERR = 2'b10` on unmapped offset).
- **Data In (`AXI4-Stream Slave` `s_axis_tb_*`):** `TDATA[31:0]`, `TKEEP[3:0]`, `TVALID`, `TREADY`, `TLAST`.
- **Data Out (`AXI4-Stream Master` `m_axis_iq_*`):** `TDATA[31:0] = {Q[15:0], I[15:0]}`, `TVALID`, `TREADY`, `TLAST` (asserted on final sample of final OFDM symbol in slot), `TUSER[7:0]`:
  - `TUSER[3:0]`: `sym_idx` (`0..13`)
  - `TUSER[4]`: `is_cp` (`1` during CP sample, `0` during active FFT payload)
  - `TUSER[6:5]`: `fft_size` (`0`: 64, `1`: 128, `2`: 256)
  - `TUSER[7]`: `slot_start` (`1` on very first sample of the slot)
- **Interrupt:** `irq_o` = `|(IRQ_STAT & IRQ_EN)`.

### 3.2 Complete AXI4-Lite CSR Register Map

| Offset | Name | Reset | Access | Bit Definition & Legality Rules |
| :---: | :--- | :---: | :---: | :--- |
| `0x00` | `CTRL` | `0x0000_0000` | RW / SC | `[0]` `EN`, `[1]` `SOFT_RST` (SC, clears datapath/counters), `[2]` `START_SLOT` (SC pulse), `[5:3]` `DBG_TAP_SEL` (`0`=IQ Out, `1`=CRC, `2`=Scram, `3`=QAM, `4`=RE Grid), `[6]` `LOOPBACK_BYPASS` |
| `0x04` | `CFG_SLOT` | `0x0001_0080` | RW | `[1:0]` `MOD_ORDER`, `[3:2]` `FFT_SIZE`, `[4]` `CP_TYPE`, `[5]` `CRC_TYPE`, `[6]` `CRC_BYPASS`, `[7]` `SCRAM_EN`, `[19:8]` `TB_LEN_BYTES` |
| `0x08` | `CFG_SCRAM` | `0x0000_0001` | RW | `[15:0]` `RNTI`, `[25:16]` `N_ID` (`<= 1007`), `[26]` `CW_IDX`, `[31]` `SCRAM_REINIT_SYM` |
| `0x0C` | `CFG_GRID` | `0x0001_0400` | RW | `[7:0]` `START_RB`, `[15:8]` `NUM_RB`, `[23:16]` `NUM_SYMS` (`1..14`), `[31:24]` `DMRS_SYM_MASK` |
| `0x10` | `STATUS` | `0x0000_0000` | RO | `[0]` `BUSY`, `[1]` `DONE`, `[2]` `CRC_ACTIVE`, `[3]` `IFFT_ACTIVE`, `[11:4]` `CUR_SYM`, `[19:12]` `FIFO_LVL` |
| `0x14` | `IRQ_EN` | `0x0000_0000` | RW | `[0]` `SLOT_DONE_IE`, `[1]` `CFG_ERR_IE`, `[2]` `UNDERFLOW_IE`, `[3]` `OVERFLOW_IE` |
| `0x18` | `IRQ_STAT` | `0x0000_0000` | W1C | `[0]` `SLOT_DONE`, `[1]` `CFG_ERR`, `[2]` `UNDERFLOW`, `[3]` `OVERFLOW` |
| `0x1C` | `ERR_STAT` | `0x0000_0000` | RO/W1C | `[0]` `ERR_FFT_SIZE` (`FFT_SIZE==3`), `[1]` `ERR_RB_BOUNDS` (`START_RB+NUM_RB > N_RB_max` or `NUM_RB==0`), `[2]` `ERR_NUM_SYMS` (`0` or `>14`), `[3]` `ERR_TB_LEN` (`TB_LEN_BYTES==0` or exceeds slot capacity) |
| `0x20` | `PKT_CNT` | `0x0000_0000` | RO | Completed slots counter |
| `0x24` | `PERF_CYC` | `0x0000_0000` | RO | Active cycle count of most recent completed slot |
| `0x28` | `VERSION` | `0x3547_0100` | RO | Constant hardware version ID |

#### Configuration Error (`CFG_ERR`) & Reset Semantics
- When `CTRL.START_SLOT` is pulsed while `CTRL.EN == 1`, hardware validates `FFT_SIZE`, `START_RB + NUM_RB`, `NUM_SYMS`, and `TB_LEN_BYTES` (`<=` total available PDSCH data bits across non-DM-RS and DM-RS subcarriers). Invalid configs immediately latch `ERR_STAT`, assert `IRQ_STAT.CFG_ERR`, and abort slot launch cleanly without entering `BUSY`.
- Asserting `CTRL.SOFT_RST` or `rst_n == 0` flushes all pipeline FIFOs, clears `BUSY`/`DONE`/`PKT_CNT`, and drops `m_axis_iq_tvalid` cleanly on the next clock edge.
