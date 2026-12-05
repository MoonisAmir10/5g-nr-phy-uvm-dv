#include "nr_phy_model.hpp"

#include <cmath>

namespace nr_phy {

int fft_len(FftSize sz) {
    switch (sz) {
        case FftSize::FFT64:  return 64;
        case FftSize::FFT128: return 128;
        case FftSize::FFT256: return 256;
    }
    return 64;
}

int max_rb(FftSize sz) {
    switch (sz) {
        case FftSize::FFT64:  return 4;
        case FftSize::FFT128: return 8;
        case FftSize::FFT256: return 16;
    }
    return 4;
}

int cp_len(FftSize sz, CpType cp, int sym_idx) {
    if (cp == CpType::EXTENDED) {
        switch (sz) {
            case FftSize::FFT64:  return 16;
            case FftSize::FFT128: return 32;
            case FftSize::FFT256: return 64;
        }
    }
    // Normal CP (symbol 0 has slightly longer CP matching NR slot proportions)
    const bool first = (sym_idx == 0);
    switch (sz) {
        case FftSize::FFT64:  return first ? 5 : 4;
        case FftSize::FFT128: return first ? 10 : 9;
        case FftSize::FFT256: return first ? 20 : 18;
    }
    return 4;
}

int ifft_backoff_gain(FftSize sz) {
    return (sz == FftSize::FFT64) ? 32 : 64;
}

int slot_data_re_count(const SlotConfig& cfg) {
    int total = 0;
    const int sc_per_rb = 12;
    for (int sym = 0; sym < static_cast<int>(cfg.num_syms); ++sym) {
        const bool is_dmrs = (sym < 8) && (((cfg.dmrs_sym_mask >> sym) & 1u) != 0u);
        const int re_per_rb = is_dmrs ? (sc_per_rb / 2) : sc_per_rb;
        total += static_cast<int>(cfg.num_rb) * re_per_rb;
    }
    return total;
}

int slot_avail_bits(const SlotConfig& cfg) {
    return slot_data_re_count(cfg) * mod_bits(cfg.mod_order);
}

uint16_t validate_config(const SlotConfig& cfg) {
    uint16_t err = 0u;
    const uint8_t fraw = static_cast<uint8_t>(cfg.fft_size);
    if (fraw > 2u) {
        err |= ERR_FFT_SIZE;
    }
    const int n_rb_max = (fraw <= 2u) ? max_rb(cfg.fft_size) : 4;
    if (cfg.num_rb == 0 || (static_cast<int>(cfg.start_rb) + static_cast<int>(cfg.num_rb) > n_rb_max)) {
        err |= ERR_RB_BOUNDS;
    }
    if (cfg.num_syms == 0 || cfg.num_syms > 14) {
        err |= ERR_NUM_SYMS;
    }
    const int crc_bytes = cfg.crc_bypass ? 0 : ((cfg.crc_type == CrcType::CRC24A) ? 3 : 2);
    const int total_tx_bits = (static_cast<int>(cfg.tb_len_bytes) + crc_bytes) * 8;
    const int avail_bits = ((err & (ERR_FFT_SIZE | ERR_RB_BOUNDS | ERR_NUM_SYMS)) == 0u)
                               ? slot_avail_bits(cfg)
                               : 0;
    if (cfg.tb_len_bytes == 0 || total_tx_bits > avail_bits) {
        err |= ERR_TB_LEN;
    }
    return err;
}

int sc_to_fft_bin(int sc_idx, int n_fft, int n_rb_max) {
    const int half_active = (n_rb_max * 12) / 2;
    if (sc_idx < half_active) {
        return n_fft - half_active + sc_idx;
    }
    return 1 + (sc_idx - half_active);
}

void nr_re_dmrs_map(
    const SlotConfig& cfg,
    const std::vector<Complex16>& data_syms_q,
    const std::vector<ComplexF>& data_syms_f,
    std::vector<Complex16>& grid_q,
    std::vector<ComplexF>& grid_f) {
    const int n_fft = fft_len(cfg.fft_size);
    const int n_rb_max = max_rb(cfg.fft_size);
    const int n_syms = static_cast<int>(cfg.num_syms);

    grid_q.assign(static_cast<size_t>(n_syms * n_fft), Complex16{0, 0});
    grid_f.assign(static_cast<size_t>(n_syms * n_fft), ComplexF{0.0, 0.0});

    size_t data_idx = 0;
    const double dmrs_amp_f = 1.0 / std::sqrt(2.0);

    for (int sym = 0; sym < n_syms; ++sym) {
        const bool is_dmrs = (sym < 8) && (((cfg.dmrs_sym_mask >> sym) & 1u) != 0u);
        GoldScrambler dmrs_sc;
        if (is_dmrs) {
            dmrs_sc.init_fast(GoldScrambler::compute_dmrs_c_init(cfg.n_id, sym, 0));
            // Advance past lower unused PRBs so DM-RS depends strictly on subcarrier index
            const int skip_pilots = static_cast<int>(cfg.start_rb) * 6;
            for (int p = 0; p < skip_pilots; ++p) {
                (void)dmrs_sc.next_bit();
                (void)dmrs_sc.next_bit();
            }
        }

        const size_t sym_base = static_cast<size_t>(sym * n_fft);
        for (int rb = 0; rb < static_cast<int>(cfg.num_rb); ++rb) {
            for (int k = 0; k < 12; ++k) {
                const int sc_idx = (static_cast<int>(cfg.start_rb) + rb) * 12 + k;
                const int bin = sc_to_fft_bin(sc_idx, n_fft, n_rb_max);
                if (is_dmrs && ((k & 1) == 0)) {
                    const int b0 = static_cast<int>(dmrs_sc.next_bit());
                    const int b1 = static_cast<int>(dmrs_sc.next_bit());
                    const int s_re = 1 - 2 * b0;
                    const int s_im = 1 - 2 * b1;
                    grid_q[sym_base + static_cast<size_t>(bin)] = Complex16{
                        static_cast<int16_t>(s_re * kDmrsQpskAmpQ214),
                        static_cast<int16_t>(s_im * kDmrsQpskAmpQ214),
                    };
                    grid_f[sym_base + static_cast<size_t>(bin)] = ComplexF{
                        static_cast<double>(s_re) * dmrs_amp_f,
                        static_cast<double>(s_im) * dmrs_amp_f,
                    };
                } else {
                    if (data_idx < data_syms_q.size()) {
                        grid_q[sym_base + static_cast<size_t>(bin)] = data_syms_q[data_idx];
                    }
                    if (data_idx < data_syms_f.size()) {
                        grid_f[sym_base + static_cast<size_t>(bin)] = data_syms_f[data_idx];
                    }
                    ++data_idx;
                }
            }
        }
    }
}

} // namespace nr_phy
