#include "nr_phy_model.hpp"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <random>

namespace nr_phy {

namespace {

std::vector<uint8_t> scramble_bytes_with_cfg(const SlotConfig& cfg, const std::vector<uint8_t>& in_bytes) {
    if (!cfg.scram_en) {
        return in_bytes;
    }
    const uint32_t c_init = GoldScrambler::compute_c_init(cfg.rnti, cfg.n_id, cfg.cw_idx);
    if (!cfg.scram_reinit_sym) {
        return nr_scramble_bytes(in_bytes, c_init, true);
    }

    const int qm = mod_bits(cfg.mod_order);
    const size_t total_bits = in_bytes.size() * 8;
    std::vector<uint8_t> out(in_bytes.size(), 0u);

    size_t bit_cursor = 0;
    for (int sym = 0; sym < static_cast<int>(cfg.num_syms) && bit_cursor < total_bits; ++sym) {
        const bool is_dmrs = (sym < 8) && (((cfg.dmrs_sym_mask >> sym) & 1u) != 0u);
        const int re_per_rb = is_dmrs ? 6 : 12;
        const size_t sym_bits = static_cast<size_t>(cfg.num_rb) * static_cast<size_t>(re_per_rb) * static_cast<size_t>(qm);

        GoldScrambler sc;
        sc.init_fast(c_init);
        const size_t end_bit = std::min(total_bits, bit_cursor + sym_bits);
        for (; bit_cursor < end_bit; ++bit_cursor) {
            const uint8_t in_b = static_cast<uint8_t>((in_bytes[bit_cursor / 8] >> (7 - (bit_cursor % 8))) & 1u);
            const uint8_t sc_b = static_cast<uint8_t>(in_b ^ sc.next_bit());
            out[bit_cursor / 8] |= static_cast<uint8_t>(sc_b << (7 - (bit_cursor % 8)));
        }
    }
    return out;
}

} // namespace

SlotResult NrTxPipeline::run(const SlotConfig& cfg, const std::vector<uint8_t>& tb_bytes) const {
    SlotResult res;
    res.err_flags = validate_config(cfg);
    if (res.err_flags != 0u || tb_bytes.size() != static_cast<size_t>(cfg.tb_len_bytes)) {
        res.valid = false;
        return res;
    }

    // Stage 1: CRC
    res.crc_bytes = nr_crc_attach(tb_bytes, cfg.crc_type, cfg.crc_bypass);

    // Stage 2: Gold Scrambler
    res.scram_bytes = scramble_bytes_with_cfg(cfg, res.crc_bytes);

    // Stage 3: Gray QAM Mapper
    const int n_data_res = slot_data_re_count(cfg);
    res.qam_syms = nr_modulate_q214(res.scram_bytes, cfg.mod_order, n_data_res);
    res.qam_syms_f = nr_modulate_float(res.scram_bytes, cfg.mod_order, n_data_res);

    // Stage 4: RE + DM-RS Mapper
    nr_re_dmrs_map(cfg, res.qam_syms, res.qam_syms_f, res.re_grid, res.re_grid_f);

    // Stage 5: Fixed-point & Floating-point IFFT + CP
    nr_ifft_cp_fixed(cfg, res.re_grid, res.iq_out, res.iq_tuser, &res.clip_count);
    nr_ifft_cp_float(cfg, res.re_grid_f, res.iq_ref_f);

    // Time-domain SQNR (dB) and frequency-domain EVM (%)
    double sig_pow = 0.0;
    double err_pow = 0.0;
    for (size_t i = 0; i < res.iq_out.size(); ++i) {
        const double fx_re = static_cast<double>(res.iq_out[i].re) / kQ214Scale;
        const double fx_im = static_cast<double>(res.iq_out[i].im) / kQ214Scale;
        const double rf_re = res.iq_ref_f[i].re;
        const double rf_im = res.iq_ref_f[i].im;
        sig_pow += rf_re * rf_re + rf_im * rf_im;
        const double dre = fx_re - rf_re;
        const double dim = fx_im - rf_im;
        err_pow += dre * dre + dim * dim;
    }
    res.sqnr_db = (err_pow > 1e-18) ? (10.0 * std::log10(sig_pow / err_pow)) : 120.0;

    NrRxAnalyzer rx;
    const RxEvalResult rx_res = rx.evaluate(cfg, tb_bytes, res.iq_out, &res.re_grid_f, 1e9);
    res.evm_pct = rx_res.evm_pct;
    res.valid = true;
    return res;
}

RxEvalResult NrRxAnalyzer::evaluate(
    const SlotConfig& cfg,
    const std::vector<uint8_t>& expected_tb_bytes,
    const std::vector<Complex16>& iq_samples,
    const std::vector<ComplexF>* ref_grid_f,
    double snr_db,
    uint64_t noise_seed) const {
    RxEvalResult out;
    const int n_fft = fft_len(cfg.fft_size);
    const int n_rb_max = max_rb(cfg.fft_size);
    const int gain = ifft_backoff_gain(cfg.fft_size);
    const int n_syms = static_cast<int>(cfg.num_syms);

    size_t expected_len = 0;
    for (int sym = 0; sym < n_syms; ++sym) {
        expected_len += static_cast<size_t>(cp_len(cfg.fft_size, cfg.cp_type, sym) + n_fft);
    }
    if (iq_samples.size() != expected_len) {
        out.evm_pct = 999.0;
        return out;
    }

    // Optional AWGN injection calibrated to active OFDM time-domain signal power
    std::vector<ComplexF> rx_time(expected_len);
    double td_sig_pow = 0.0;
    for (size_t i = 0; i < expected_len; ++i) {
        rx_time[i] = ComplexF{
            static_cast<double>(iq_samples[i].re) / kQ214Scale,
            static_cast<double>(iq_samples[i].im) / kQ214Scale,
        };
        td_sig_pow += rx_time[i].re * rx_time[i].re + rx_time[i].im * rx_time[i].im;
    }
    const double mean_td_pow = td_sig_pow / static_cast<double>(expected_len);

    // Total signal power across N_FFT samples occupies only active subcarriers;
    // calibrate SNR per active subcarrier: noise_var_td = mean_td_pow * (N_FFT / N_active_sc) / snr_lin
    const double active_sc_est = static_cast<double>(cfg.num_rb) * 12.0;
    const double bw_ratio = static_cast<double>(n_fft) / std::max(1.0, active_sc_est);
    if (snr_db < 200.0 && mean_td_pow > 0.0) {
        const double snr_lin = std::pow(10.0, snr_db / 10.0);
        const double noise_var_td = (mean_td_pow * bw_ratio) / snr_lin;
        const double sigma = std::sqrt(noise_var_td * 0.5);
        std::mt19937_64 rng(noise_seed);
        std::normal_distribution<double> gauss(0.0, sigma);
        for (size_t i = 0; i < expected_len; ++i) {
            rx_time[i].re += gauss(rng);
            rx_time[i].im += gauss(rng);
        }
    }

    const double scale_back = static_cast<double>(gain) / static_cast<double>(n_fft);
    std::vector<ComplexF> eq_data_syms;
    double ref_pow = 0.0;
    double evm_err_pow = 0.0;

    size_t cursor = 0;
    for (int sym = 0; sym < n_syms; ++sym) {
        const int cp = cp_len(cfg.fft_size, cfg.cp_type, sym);
        cursor += static_cast<size_t>(cp);
        std::vector<ComplexF> sym_buf(n_fft);
        for (int n = 0; n < n_fft; ++n) {
            sym_buf[static_cast<size_t>(n)] = rx_time[cursor++];
        }
        nr_fft_radix2_float(sym_buf, false);
        for (auto& s : sym_buf) {
            s.re *= scale_back;
            s.im *= scale_back;
        }

        const bool is_dmrs = (sym < 8) && (((cfg.dmrs_sym_mask >> sym) & 1u) != 0u);
        for (int rb = 0; rb < static_cast<int>(cfg.num_rb); ++rb) {
            for (int k = 0; k < 12; ++k) {
                const int sc_idx = (static_cast<int>(cfg.start_rb) + rb) * 12 + k;
                const int bin = sc_to_fft_bin(sc_idx, n_fft, n_rb_max);
                const ComplexF rx_re_val = sym_buf[static_cast<size_t>(bin)];
                if (ref_grid_f != nullptr) {
                    const ComplexF ref_val = (*ref_grid_f)[static_cast<size_t>(sym * n_fft + bin)];
                    ref_pow += ref_val.re * ref_val.re + ref_val.im * ref_val.im;
                    const double dre = rx_re_val.re - ref_val.re;
                    const double dim = rx_re_val.im - ref_val.im;
                    evm_err_pow += dre * dre + dim * dim;
                }
                if (!(is_dmrs && ((k & 1) == 0))) {
                    eq_data_syms.push_back(rx_re_val);
                }
            }
        }
    }

    if (ref_grid_f != nullptr && ref_pow > 1e-18) {
        out.evm_pct = 100.0 * std::sqrt(evm_err_pow / ref_pow);
        out.sqnr_db = (evm_err_pow > 1e-18) ? (10.0 * std::log10(ref_pow / evm_err_pow)) : 120.0;
    }

    const int crc_bytes_len = cfg.crc_bypass ? 0 : ((cfg.crc_type == CrcType::CRC24A) ? 3 : 2);
    const size_t total_rx_bytes = static_cast<size_t>(cfg.tb_len_bytes) + static_cast<size_t>(crc_bytes_len);
    const std::vector<uint8_t> rx_scram = nr_demodulate_hard(eq_data_syms, cfg.mod_order, total_rx_bytes);
    const std::vector<uint8_t> rx_crc = scramble_bytes_with_cfg(cfg, rx_scram);

    out.crc_ok = nr_crc_check(rx_crc, cfg.crc_type, cfg.crc_bypass);
    out.rx_tb_bytes.assign(
        rx_crc.begin(),
        rx_crc.begin() + static_cast<ptrdiff_t>(std::min(static_cast<size_t>(cfg.tb_len_bytes), rx_crc.size())));

    if (expected_tb_bytes.size() == out.rx_tb_bytes.size()) {
        out.total_bits = static_cast<uint32_t>(expected_tb_bytes.size() * 8u);
        for (size_t i = 0; i < expected_tb_bytes.size(); ++i) {
            uint8_t diff = static_cast<uint8_t>(expected_tb_bytes[i] ^ out.rx_tb_bytes[i]);
            while (diff != 0u) {
                out.bit_errors += static_cast<uint32_t>(diff & 1u);
                diff >>= 1;
            }
        }
        out.uncoded_ber = (out.total_bits > 0)
                              ? (static_cast<double>(out.bit_errors) / static_cast<double>(out.total_bits))
                              : 0.0;
    }

    return out;
}

} // namespace nr_phy
