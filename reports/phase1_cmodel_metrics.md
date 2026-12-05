# Phase 1 — C++17 3GPP 5G NR PHY Model vs. Python `numpy.fft` Validation

> **Disclaimer:** This work was created by Gemini 4 Neon.

- **Configurations Swept:** `24` (`4` modulation orders × `3` FFT sizes × `2` CP modes, with CRC, `N_c=1600` Gold scrambling, and Type-1 DM-RS).
- **Stages 1–4 Equivalence (`CRC24A/16`, `Gold Scrambler`, `Gray QAM Q2.14`, `RE + DM-RS Grid`):** **100% BIT-EXACT** (`0` mismatches).
- **Stage 5 Fixed-Point Radix-2 DIF IFFT (`Q2.14`):** Max EVM = **`0.0203%`** (3GPP TS 38.104 256-QAM ceiling = `3.50%`), Min Time-Domain SQNR = **`72.81 dB`**, Total Saturation Clips = **`0`**.

| Mod | FFT | CP Type | TB Bytes | IQ Samples | Stages 1–4 | EVM (%) | SQNR (dB) | Clips | Status |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| QPSK | 64 | Normal | 38 | 273 | BIT_EXACT | 0.0153 | 75.56 | 0 | **PASS** |
| 16QAM | 64 | Normal | 80 | 273 | BIT_EXACT | 0.0149 | 75.74 | 0 | **PASS** |
| 64QAM | 64 | Normal | 122 | 273 | BIT_EXACT | 0.0132 | 76.67 | 0 | **PASS** |
| 256QAM | 64 | Normal | 164 | 273 | BIT_EXACT | 0.0132 | 76.54 | 0 | **PASS** |
| QPSK | 64 | Extended | 38 | 320 | BIT_EXACT | 0.0143 | 76.09 | 0 | **PASS** |
| 16QAM | 64 | Extended | 80 | 320 | BIT_EXACT | 0.0158 | 75.08 | 0 | **PASS** |
| 64QAM | 64 | Extended | 122 | 320 | BIT_EXACT | 0.0127 | 76.82 | 0 | **PASS** |
| 256QAM | 64 | Extended | 164 | 320 | BIT_EXACT | 0.0132 | 76.48 | 0 | **PASS** |
| QPSK | 128 | Normal | 80 | 549 | BIT_EXACT | 0.0180 | 73.95 | 0 | **PASS** |
| 16QAM | 128 | Normal | 164 | 549 | BIT_EXACT | 0.0178 | 73.84 | 0 | **PASS** |
| 64QAM | 128 | Normal | 192 | 549 | BIT_EXACT | 0.0178 | 73.78 | 0 | **PASS** |
| 256QAM | 128 | Normal | 192 | 549 | BIT_EXACT | 0.0190 | 73.33 | 0 | **PASS** |
| QPSK | 128 | Extended | 80 | 640 | BIT_EXACT | 0.0179 | 73.96 | 0 | **PASS** |
| 16QAM | 128 | Extended | 164 | 640 | BIT_EXACT | 0.0189 | 73.57 | 0 | **PASS** |
| 64QAM | 128 | Extended | 192 | 640 | BIT_EXACT | 0.0182 | 73.69 | 0 | **PASS** |
| 256QAM | 128 | Extended | 192 | 640 | BIT_EXACT | 0.0203 | 72.81 | 0 | **PASS** |
| QPSK | 256 | Normal | 164 | 1098 | BIT_EXACT | 0.0176 | 74.48 | 0 | **PASS** |
| 16QAM | 256 | Normal | 192 | 1098 | BIT_EXACT | 0.0174 | 74.29 | 0 | **PASS** |
| 64QAM | 256 | Normal | 192 | 1098 | BIT_EXACT | 0.0168 | 74.45 | 0 | **PASS** |
| 256QAM | 256 | Normal | 192 | 1098 | BIT_EXACT | 0.0174 | 74.11 | 0 | **PASS** |
| QPSK | 256 | Extended | 164 | 1280 | BIT_EXACT | 0.0171 | 74.56 | 0 | **PASS** |
| 16QAM | 256 | Extended | 192 | 1280 | BIT_EXACT | 0.0176 | 74.10 | 0 | **PASS** |
| 64QAM | 256 | Extended | 192 | 1280 | BIT_EXACT | 0.0164 | 74.52 | 0 | **PASS** |
| 256QAM | 256 | Extended | 192 | 1280 | BIT_EXACT | 0.0179 | 73.64 | 0 | **PASS** |
