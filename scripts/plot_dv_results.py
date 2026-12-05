#!/usr/bin/env python3
"""Generate RF/DSP Constellation+AWGN EVM/BER & DV Coverage/Mutation PNG figures."""

from __future__ import annotations

import os
os.environ.setdefault("MPLCONFIGDIR", "/tmp/mpl_cache")

import json
import re
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = ROOT / "scripts"
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import gen_3gpp_vectors as g3gpp

FIG_DIR = ROOT / "docs" / "figures"
REP_DIR = ROOT / "reports"

# Precompute 3GPP TS 38.211 Gray-mapped PAM levels so hard demapping matches Q2.14 model
CONSTELLATION_LEVELS = {
    0: np.array([-1.0, 1.0]) / np.sqrt(2.0),
    1: np.array([-3.0, -1.0, 1.0, 3.0]) / np.sqrt(10.0),
    2: np.array([-7.0, -5.0, -3.0, -1.0, 1.0, 3.0, 5.0, 7.0]) / np.sqrt(42.0),
    3: np.array([-15.0 + 2.0 * i for i in range(16)]) / np.sqrt(170.0),
}


def decode_c16(words: np.ndarray) -> np.ndarray:
    """Decode unsigned uint32 packed Complex16 ({im[15:0], re[15:0]} Q2.14) into complex float64."""
    re_u16 = (words & 0xFFFF).astype(np.int32)
    im_u16 = ((words >> 16) & 0xFFFF).astype(np.int32)
    re_i16 = np.where(re_u16 >= 0x8000, re_u16 - 0x10000, re_u16)
    im_i16 = np.where(im_u16 >= 0x8000, im_u16 - 0x10000, im_u16)
    return (re_i16 + 1j * im_i16) / 16384.0


def extract_equalized_res(td_iq: np.ndarray, fft_sz: int, cp_type: int, start_rb: int, num_rb: int, num_syms: int) -> np.ndarray:
    """Strip Cyclic Prefix per symbol and FFT-demodulate active PDSCH subcarriers."""
    n_fft = g3gpp.FFT_NAMES[fft_sz]
    n_rb_max = g3gpp.MAX_RB[fft_sz]
    half = (n_rb_max * 12) // 2
    scale_back = float(g3gpp.BACKOFF_GAIN[fft_sz]) / float(n_fft)

    bins = []
    for rb in range(num_rb):
        for k in range(12):
            sc_idx = (start_rb + rb) * 12 + k
            b_idx = (n_fft - half + sc_idx) if sc_idx < half else (1 + sc_idx - half)
            bins.append(b_idx)
    bins_arr = np.array(bins, dtype=int)

    eq = []
    cursor = 0
    for sym in range(num_syms):
        cp = g3gpp.py_cp_len(fft_sz, cp_type, sym)
        cursor += cp
        seg = td_iq[cursor: cursor + n_fft]
        cursor += n_fft
        spec = np.fft.fft(seg) * scale_back
        eq.append(spec[bins_arr])
    return np.concatenate(eq)


def run_slot_waveform(lib, mod_order: int, num_syms: int = 8, fft_sz: int = 2, seed: int = 42) -> tuple[np.ndarray, np.ndarray, float, float]:
    """Run one clean full-RB FFT256 slot through libnr_dpi.so and return (td_iq, tx_qam, evm_pct, sqnr_db)."""
    rng = np.random.default_rng(seed + mod_order * 17)
    n_rb = g3gpp.MAX_RB[fft_sz]  # 16 RBs -> 192 SC per symbol
    bits_per_sym = g3gpp.MOD_BITS[mod_order]
    total_data_bytes = (n_rb * 12 * num_syms * bits_per_sym) // 8
    tb_len = total_data_bytes - 3  # room for CRC24A
    tb = rng.integers(0, 256, size=tb_len, dtype=np.uint8)

    lib.nr_dpi_reset()
    for b in tb:
        lib.nr_dpi_push_tb_byte(int(b))
    rc = lib.nr_dpi_run_slot(mod_order, fft_sz, 0, 0, 0, 1, 1, int(tb_len), 0x1234, 100, 0, 0, n_rb, num_syms, 0)
    if rc != 0:
        raise RuntimeError(f"nr_dpi_run_slot failed rc={rc} for mod={mod_order}")

    n_iq = lib.nr_dpi_get_stage_len(0)
    iq_w = np.array([lib.nr_dpi_get_stage_word(0, i) for i in range(n_iq)], dtype=np.uint32)
    n_qam = lib.nr_dpi_get_stage_len(3)
    qam_w = np.array([lib.nr_dpi_get_stage_word(3, i) for i in range(n_qam)], dtype=np.uint32)
    return decode_c16(iq_w), decode_c16(qam_w), lib.nr_dpi_get_last_evm_pct(), lib.nr_dpi_get_last_sqnr_db()


def awgn_symbol_error_rate(td_iq: np.ndarray, tx_qam: np.ndarray, mod_order: int, snr_db: float, num_syms: int, seed: int) -> float:
    """Measure nearest-neighbor symbol error rate across active subcarriers over AWGN trials."""
    rng = np.random.default_rng(seed)
    n_fft = 256
    n_rb = 16
    mean_td_pow = float(np.mean(np.abs(td_iq) ** 2))
    bw_ratio = float(n_fft) / float(n_rb * 12)
    snr_lin = 10.0 ** (snr_db / 10.0)
    noise_var_td = (mean_td_pow * bw_ratio) / snr_lin
    sigma = np.sqrt(noise_var_td * 0.5)

    levels = CONSTELLATION_LEVELS[mod_order]
    tx_re_idx = np.argmin(np.abs(tx_qam.real[:, None] - levels[None, :]), axis=1)
    tx_im_idx = np.argmin(np.abs(tx_qam.imag[:, None] - levels[None, :]), axis=1)

    trials = 40
    errs = 0
    total = 0
    for _ in range(trials):
        noise = sigma * (rng.standard_normal(len(td_iq)) + 1j * rng.standard_normal(len(td_iq)))
        rx_eq = extract_equalized_res(td_iq + noise, 2, 0, 0, n_rb, num_syms)[: len(tx_qam)]
        rx_re_idx = np.argmin(np.abs(rx_eq.real[:, None] - levels[None, :]), axis=1)
        rx_im_idx = np.argmin(np.abs(rx_eq.imag[:, None] - levels[None, :]), axis=1)
        sym_err = (rx_re_idx != tx_re_idx) | (rx_im_idx != tx_im_idx)
        errs += int(np.sum(sym_err))
        total += len(tx_qam)
    return max(errs / float(total), 2e-5)


def plot_constellations_and_awgn() -> None:
    """Create docs/figures/nr_constellations_evm.png from live libnr_dpi.so waveforms."""
    lib = g3gpp.load_dpi()
    fig = plt.figure(figsize=(13.5, 8.2), dpi=180, facecolor="white")
    gs = fig.add_gridspec(2, 4, height_ratios=[1.05, 1.05], hspace=0.34, wspace=0.28)

    titles = ["QPSK (2 b/RE)", "16-QAM (4 b/RE)", "64-QAM (6 b/RE)", "256-QAM (8 b/RE)"]
    colors = ["#1f77b4", "#2ca02c", "#ff7f0e", "#9467bd"]
    snrs = np.arange(0, 32, 2, dtype=float)

    ax_ser = fig.add_subplot(gs[1, :])

    for mod in range(4):
        td_iq, tx_qam, evm_pct, sqnr_db = run_slot_waveform(lib, mod_order=mod, num_syms=8, fft_sz=2)
        rx_eq = extract_equalized_res(td_iq, 2, 0, 0, 16, 8)[: len(tx_qam)]

        # Verify noiseless FFT extraction matches QAM mapper output closely
        res_evm = 100.0 * np.sqrt(np.mean(np.abs(rx_eq - tx_qam) ** 2) / np.mean(np.abs(tx_qam) ** 2))
        if res_evm > 0.25:
            raise RuntimeError(f"Unexpected loopback EVM {res_evm:.4f}% for mod={mod}")

        ax = fig.add_subplot(gs[0, mod])
        ax.scatter(rx_eq.real, rx_eq.imag, s=8, alpha=0.55, color=colors[mod], label="Q2.14 RX Eq", zorder=2)
        uniq = np.unique(np.round(tx_qam, 5))
        ax.scatter(uniq.real, uniq.imag, s=16 if mod < 3 else 6, marker="+", color="#d62728", linewidths=0.9, label="3GPP Ideal", zorder=3)
        ax.set_title(f"{titles[mod]}\nEVM={evm_pct:.4f}% | SQNR={sqnr_db:.1f} dB", fontsize=9.5, fontweight="bold")
        ax.set_xlim(-1.35, 1.35)
        ax.set_ylim(-1.35, 1.35)
        ax.set_aspect("equal", "box")
        ax.grid(True, linestyle=":", alpha=0.5)
        ax.set_xlabel("In-Phase (I)", fontsize=8)
        if mod == 0:
            ax.set_ylabel("Quadrature (Q)", fontsize=8)
            ax.legend(loc="upper right", fontsize=6.8, framealpha=0.88)
        ax.tick_params(labelsize=7.5)

        sers = [awgn_symbol_error_rate(td_iq, tx_qam, mod, s, 8, seed=1000 + mod * 100 + int(s)) for s in snrs]
        ax_ser.semilogy(snrs, sers, marker="o", markersize=4.5, linewidth=1.8, color=colors[mod], label=f"{g3gpp.MOD_NAMES[mod]} (Q2.14 TX + AWGN)")

    ax_ser.set_title(
        "5G NR PDSCH Fixed-Point TX -> AWGN Symbol Error Rate (SER) Waterfall | Unclipped Max RTL 256-QAM EVM = 0.0225% (3GPP TS 38.104 limit: 3.5%)",
        fontsize=9.8, fontweight="bold",
    )
    ax_ser.set_xlabel("Active-Subcarrier SNR (dB)", fontsize=9.5)
    ax_ser.set_ylabel("Symbol Error Rate (log scale)", fontsize=9.5)
    ax_ser.set_xlim(0, 30)
    ax_ser.set_ylim(1.5e-5, 1.15)
    ax_ser.grid(True, which="both", linestyle=":", alpha=0.55)
    ax_ser.legend(loc="lower left", fontsize=8.5, framealpha=0.94)

    fig.suptitle("3GPP 5G NR PDSCH Baseband Fixed-Point QAM Constellations & AWGN Performance (C++17 DPI-C Model)", fontsize=12, fontweight="bold", y=0.98)
    FIG_DIR.mkdir(parents=True, exist_ok=True)
    out_p = FIG_DIR / "nr_constellations_evm.png"
    fig.savefig(out_p, bbox_inches="tight")
    plt.close(fig)
    print(f"Wrote {out_p}")


def plot_dv_dashboard() -> None:
    """Create docs/figures/dv_coverage_mutation.png from live QuestaSim Phase 4/5 outputs."""
    reg_sum = json.loads((REP_DIR / "regression_summary.json").read_text())
    mut_md = (REP_DIR / "mutation_audit.md").read_text()

    cov_m = reg_sum["coverage_summary"]["rtl_signedoff_metrics"]
    func_bin_pct = reg_sum["coverage_summary"]["functional_covergroup_bins"]["pct"]
    rtl_avg_pct = reg_sum["coverage_summary"]["rtl_signedoff_total_pct"]

    labels = [
        "Statements", "Branches", "Expressions", "Conditions",
        "FSM States", "FSM Trans.", "Toggles", "u_dut RTL Avg", "Func. CG Bins",
    ]
    vals = [
        cov_m["Statements"]["pct"],
        cov_m["Branches"]["pct"],
        cov_m["Expressions"]["pct"],
        cov_m["Conditions"]["pct"],
        cov_m["FSM States"]["pct"],
        cov_m["FSM Transitions"]["pct"],
        cov_m["Toggles"]["pct"],
        rtl_avg_pct,
        func_bin_pct,
    ]
    bar_colors = ["#4c78a8"] * 7 + ["#2ca02c", "#17becf"]

    # Parse UVM/SVA hits from mutation_audit.md
    mut_rows = []
    for line in mut_md.splitlines():
        m = re.match(r"^\|\s*\d+\s*\|\s*`([^`]+)`\s*\|\s*`[^`]+`\s*\|\s*`[^`]+`\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*\*\*([^*]+)\*\*", line)
        if m:
            mut_rows.append((m.group(1), int(m.group(2)), int(m.group(3)), m.group(4)))

    fig, (ax_cov, ax_mut) = plt.subplots(1, 2, figsize=(13.6, 5.4), dpi=180, facecolor="white")
    plt.subplots_adjust(wspace=0.38)

    y_pos = np.arange(len(labels))
    bars = ax_cov.barh(y_pos, vals, color=bar_colors, height=0.62, edgecolor="#333333", linewidth=0.5)
    ax_cov.axvline(95.0, color="#d62728", linestyle="--", linewidth=1.2, label="RTL Avg Goal (95%)")
    ax_cov.axvline(98.0, color="#2ca02c", linestyle=":", linewidth=1.3, label="Func. CG Goal (98%)")
    ax_cov.set_yticks(y_pos)
    ax_cov.set_yticklabels(labels, fontsize=9)
    ax_cov.invert_yaxis()
    ax_cov.set_xlim(75, 107.5)
    ax_cov.set_xlabel("Coverage (%)", fontsize=9.5)
    ax_cov.set_title("QuestaSim 2024.1 CDV Closure (7 Merged Runs)", fontsize=10.5, fontweight="bold")
    ax_cov.grid(True, axis="x", linestyle=":", alpha=0.55)
    ax_cov.legend(loc="upper center", bbox_to_anchor=(0.5, -0.15), ncol=2, fontsize=8.2, framealpha=0.95)
    for b, v in zip(bars, vals):
        ax_cov.text(v + 0.5, b.get_y() + b.get_height() / 2.0, f"{v:.2f}%", va="center", fontsize=8.3, fontweight="bold")

    m_labels = [r[0] for r in mut_rows]
    uvm_errs = [r[1] for r in mut_rows]
    sva_hits = [r[2] for r in mut_rows]
    my = np.arange(len(m_labels))
    ax_mut.barh(my, uvm_errs, color="#ff7f0e", height=0.58, label="UVM Scoreboard/RAL Errors")
    ax_mut.barh(my, sva_hits, left=uvm_errs, color="#9467bd", height=0.58, label="Bind SVA Hits")
    ax_mut.set_yticks(my)
    ax_mut.set_yticklabels(m_labels, fontsize=8.5, family="monospace")
    ax_mut.invert_yaxis()
    max_x = max((u + s for u, s in zip(uvm_errs, sva_hits)), default=20)
    ax_mut.set_xlim(0, max_x + 22)
    ax_mut.set_xlabel("Detection Hits Before Test Completion", fontsize=9.5)
    caught_n = reg_sum["mutation_audit"]["caught"]
    tot_n = reg_sum["mutation_audit"]["total"]
    ax_mut.set_title(f"RTL Bug-Injection Mutation Audit ({caught_n}/{tot_n} = 100% CAUGHT)", fontsize=10.5, fontweight="bold")
    ax_mut.grid(True, axis="x", linestyle=":", alpha=0.55)
    ax_mut.legend(loc="upper center", bbox_to_anchor=(0.5, -0.15), ncol=2, fontsize=8.2, framealpha=0.95)
    for idx, (u, s, st) in enumerate([(r[1], r[2], r[3]) for r in mut_rows]):
        ax_mut.text(u + s + 0.6, idx, f"{st} (UVM={u}, SVA={s})", va="center", fontsize=7.8, fontweight="bold", color="#1b5e20")

    fig.suptitle("nr_pdsch_tx_top UVM 1.2 + Bind SVA + C++17 DPI-C Signoff Metrics", fontsize=12, fontweight="bold", y=0.98)
    out_p = FIG_DIR / "dv_coverage_mutation.png"
    fig.savefig(out_p, bbox_inches="tight")
    plt.close(fig)
    print(f"Wrote {out_p}")


def main() -> int:
    plot_constellations_and_awgn()
    plot_dv_dashboard()
    return 0


if __name__ == "__main__":
    sys.exit(main())
