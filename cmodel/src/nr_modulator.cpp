#include "nr_phy_model.hpp"

#include <cmath>
#include <limits>

namespace nr_phy {

namespace {

inline int sgn_bit(uint8_t b) {
    return (b != 0u) ? -1 : 1; // (1 - 2*b)
}

ComplexF map_symbol_bits(const uint8_t* b, ModOrder mod) {
    // TS 38.211 Sec 5.1.3 - 5.1.6 exact Gray equations
    if (mod == ModOrder::QPSK) {
        const double scale = 1.0 / std::sqrt(2.0);
        return {scale * sgn_bit(b[0]), scale * sgn_bit(b[1])};
    }
    if (mod == ModOrder::QAM16) {
        const double scale = 1.0 / std::sqrt(10.0);
        const double i_val = scale * sgn_bit(b[0]) * (2 - sgn_bit(b[2]));
        const double q_val = scale * sgn_bit(b[1]) * (2 - sgn_bit(b[3]));
        return {i_val, q_val};
    }
    if (mod == ModOrder::QAM64) {
        const double scale = 1.0 / std::sqrt(42.0);
        const double i_val = scale * sgn_bit(b[0]) * (4 - sgn_bit(b[2]) * (2 - sgn_bit(b[4])));
        const double q_val = scale * sgn_bit(b[1]) * (4 - sgn_bit(b[3]) * (2 - sgn_bit(b[5])));
        return {i_val, q_val};
    }
    const double scale = 1.0 / std::sqrt(170.0);
    const double i_val =
        scale * sgn_bit(b[0]) * (8 - sgn_bit(b[2]) * (4 - sgn_bit(b[4]) * (2 - sgn_bit(b[6]))));
    const double q_val =
        scale * sgn_bit(b[1]) * (8 - sgn_bit(b[3]) * (4 - sgn_bit(b[5]) * (2 - sgn_bit(b[7]))));
    return {i_val, q_val};
}

inline int16_t quantize_q214(double v) {
    const long q = std::lround(v * kQ214Scale);
    if (q > 32767) return 32767;
    if (q < -32768) return -32768;
    return static_cast<int16_t>(q);
}

std::vector<uint8_t> unpack_bits_msb(const std::vector<uint8_t>& bytes, size_t need_bits) {
    std::vector<uint8_t> bits(need_bits, 0u);
    const size_t avail = bytes.size() * 8;
    const size_t limit = (avail < need_bits) ? avail : need_bits;
    for (size_t i = 0; i < limit; ++i) {
        bits[i] = static_cast<uint8_t>((bytes[i / 8] >> (7 - (i % 8))) & 1u);
    }
    return bits;
}

} // namespace

int mod_bits(ModOrder m) {
    switch (m) {
        case ModOrder::QPSK:   return 2;
        case ModOrder::QAM16:  return 4;
        case ModOrder::QAM64:  return 6;
        case ModOrder::QAM256: return 8;
    }
    return 2;
}

std::vector<ComplexF> nr_modulate_float(const std::vector<uint8_t>& bytes, ModOrder mod, int num_data_res) {
    const int qm = mod_bits(mod);
    const size_t total_syms = (num_data_res > 0) ? static_cast<size_t>(num_data_res) : 0u;
    const size_t bytes_syms = (bytes.size() * 8 + static_cast<size_t>(qm) - 1) / static_cast<size_t>(qm);
    const size_t emit_syms = (total_syms > 0) ? total_syms : bytes_syms;

    const std::vector<uint8_t> bits = unpack_bits_msb(bytes, emit_syms * static_cast<size_t>(qm));
    std::vector<ComplexF> syms(emit_syms);
    for (size_t s = 0; s < emit_syms; ++s) {
        // Zero-pad symbols beyond payload end map to 0+j0 if num_data_res > payload symbols?
        // Standard bitstream zero-pads bits; keep bits[s*qm..] active up to data RE count so QAM symbols stay valid.
        syms[s] = map_symbol_bits(&bits[s * static_cast<size_t>(qm)], mod);
    }
    return syms;
}

std::vector<Complex16> nr_modulate_q214(const std::vector<uint8_t>& bytes, ModOrder mod, int num_data_res) {
    const auto fsyms = nr_modulate_float(bytes, mod, num_data_res);
    std::vector<Complex16> qsyms(fsyms.size());
    for (size_t i = 0; i < fsyms.size(); ++i) {
        qsyms[i] = Complex16{quantize_q214(fsyms[i].re), quantize_q214(fsyms[i].im)};
    }
    return qsyms;
}

std::vector<uint8_t> nr_demodulate_hard(const std::vector<ComplexF>& syms, ModOrder mod, size_t expected_bytes) {
    const int qm = mod_bits(mod);
    const int num_pts = 1 << qm;
    std::vector<ComplexF> lut(static_cast<size_t>(num_pts));
    for (int idx = 0; idx < num_pts; ++idx) {
        uint8_t bits[8] = {};
        for (int b = 0; b < qm; ++b) {
            bits[b] = static_cast<uint8_t>((idx >> (qm - 1 - b)) & 1);
        }
        lut[static_cast<size_t>(idx)] = map_symbol_bits(bits, mod);
    }

    std::vector<uint8_t> out(expected_bytes, 0u);
    size_t bit_cursor = 0;
    const size_t max_bits = expected_bytes * 8;

    for (const ComplexF& rx : syms) {
        if (bit_cursor >= max_bits) {
            break;
        }
        int best_idx = 0;
        double best_dist = std::numeric_limits<double>::max();
        for (int idx = 0; idx < num_pts; ++idx) {
            const double dre = rx.re - lut[static_cast<size_t>(idx)].re;
            const double dim = rx.im - lut[static_cast<size_t>(idx)].im;
            const double d2 = dre * dre + dim * dim;
            if (d2 < best_dist) {
                best_dist = d2;
                best_idx = idx;
            }
        }
        for (int b = 0; b < qm && bit_cursor < max_bits; ++b) {
            const uint8_t bit_val = static_cast<uint8_t>((best_idx >> (qm - 1 - b)) & 1);
            out[bit_cursor / 8] |= static_cast<uint8_t>(bit_val << (7 - (bit_cursor % 8)));
            ++bit_cursor;
        }
    }
    return out;
}

} // namespace nr_phy
