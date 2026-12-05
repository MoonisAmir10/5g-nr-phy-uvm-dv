#include "nr_phy_model.hpp"

#include <algorithm>
#include <cmath>
#include <cstddef>

namespace nr_phy {

namespace {

constexpr double kPi = 3.1415926535897932384626433832795;

int log2_int(int n) {
    int p = 0;
    while ((1 << p) < n) {
        ++p;
    }
    return p;
}

int bit_reverse(int x, int bits) {
    int r = 0;
    for (int i = 0; i < bits; ++i) {
        r = (r << 1) | ((x >> i) & 1);
    }
    return r;
}

inline int64_t round_shift_pos(int64_t v, int shift) {
    if (shift <= 0) {
        return v;
    }
    const int64_t half = int64_t{1} << (shift - 1);
    // Symmetric rounding toward +-inf for matching convergent behavior on twiddles
    return (v >= 0) ? ((v + half) >> shift) : -((-v + half) >> shift);
}

inline int16_t sat_i16(int64_t v, uint32_t* clips) {
    if (v > 32767) {
        if (clips) ++(*clips);
        return 32767;
    }
    if (v < -32768) {
        if (clips) ++(*clips);
        return -32768;
    }
    return static_cast<int16_t>(v);
}

void radix2_dif_ifft_fixed(
    const Complex16* freq_in,
    int n_fft,
    int backoff_gain,
    std::vector<Complex16>& time_out,
    uint32_t* clip_count) {
    const int m = log2_int(n_fft);
    const int out_shift = log2_int(backoff_gain); // 5 for 32 (FFT64), 6 for 64 (FFT128/256)

    // Precompute Q1.15 twiddles W_N^{+k} = cos(2*pi*k/N) + j*sin(2*pi*k/N)
    std::vector<int16_t> w_re(static_cast<size_t>(n_fft / 2));
    std::vector<int16_t> w_im(static_cast<size_t>(n_fft / 2));
    for (int k = 0; k < n_fft / 2; ++k) {
        const double ang = 2.0 * kPi * static_cast<double>(k) / static_cast<double>(n_fft);
        w_re[static_cast<size_t>(k)] = static_cast<int16_t>(std::lround(std::cos(ang) * 32767.0));
        w_im[static_cast<size_t>(k)] = static_cast<int16_t>(std::lround(std::sin(ang) * 32767.0));
    }

    std::vector<int64_t> re(static_cast<size_t>(n_fft));
    std::vector<int64_t> im(static_cast<size_t>(n_fft));
    for (int i = 0; i < n_fft; ++i) {
        re[static_cast<size_t>(i)] = static_cast<int64_t>(freq_in[i].re);
        im[static_cast<size_t>(i)] = static_cast<int64_t>(freq_in[i].im);
    }

    for (int stage = 0; stage < m; ++stage) {
        const int len = n_fft >> stage;
        const int half = len >> 1;
        const int step = 1 << stage;
        for (int blk = 0; blk < n_fft; blk += len) {
            for (int j = 0; j < half; ++j) {
                const size_t i0 = static_cast<size_t>(blk + j);
                const size_t i1 = static_cast<size_t>(blk + j + half);
                const int64_t u_re = re[i0];
                const int64_t u_im = im[i0];
                const int64_t v_re = re[i1];
                const int64_t v_im = im[i1];

                re[i0] = u_re + v_re;
                im[i0] = u_im + v_im;

                const int64_t d_re = u_re - v_re;
                const int64_t d_im = u_im - v_im;
                const size_t tw_idx = static_cast<size_t>(j * step);
                const int64_t wr = w_re[tw_idx];
                const int64_t wi = w_im[tw_idx];

                re[i1] = round_shift_pos(d_re * wr - d_im * wi, 15);
                im[i1] = round_shift_pos(d_re * wi + d_im * wr, 15);
            }
        }
    }

    time_out.resize(static_cast<size_t>(n_fft));
    for (int i = 0; i < n_fft; ++i) {
        const int src = bit_reverse(i, m);
        const int64_t sr = round_shift_pos(re[static_cast<size_t>(src)], out_shift);
        const int64_t si = round_shift_pos(im[static_cast<size_t>(src)], out_shift);
        time_out[static_cast<size_t>(i)] = Complex16{sat_i16(sr, clip_count), sat_i16(si, clip_count)};
    }
}

} // namespace

void nr_fft_radix2_float(std::vector<ComplexF>& buf, bool inverse) {
    const int n = static_cast<int>(buf.size());
    const int m = log2_int(n);

    for (int i = 0; i < n; ++i) {
        const int j = bit_reverse(i, m);
        if (i < j) {
            std::swap(buf[static_cast<size_t>(i)], buf[static_cast<size_t>(j)]);
        }
    }

    for (int len = 2; len <= n; len <<= 1) {
        const int half = len >> 1;
        const double sign = inverse ? 1.0 : -1.0;
        const double base_ang = sign * 2.0 * kPi / static_cast<double>(len);
        for (int blk = 0; blk < n; blk += len) {
            for (int j = 0; j < half; ++j) {
                const double ang = base_ang * static_cast<double>(j);
                const double wr = std::cos(ang);
                const double wi = std::sin(ang);
                const size_t i0 = static_cast<size_t>(blk + j);
                const size_t i1 = static_cast<size_t>(blk + j + half);
                const ComplexF u = buf[i0];
                const ComplexF v = buf[i1];
                const double t_re = v.re * wr - v.im * wi;
                const double t_im = v.re * wi + v.im * wr;
                buf[i0] = ComplexF{u.re + t_re, u.im + t_im};
                buf[i1] = ComplexF{u.re - t_re, u.im - t_im};
            }
        }
    }

    if (inverse) {
        const double inv_n = 1.0 / static_cast<double>(n);
        for (auto& s : buf) {
            s.re *= inv_n;
            s.im *= inv_n;
        }
    }
}

void nr_ifft_cp_fixed(
    const SlotConfig& cfg,
    const std::vector<Complex16>& grid_q,
    std::vector<Complex16>& iq_out,
    std::vector<uint8_t>& iq_tuser,
    uint32_t* clip_count) {
    const int n_fft = fft_len(cfg.fft_size);
    const int gain = ifft_backoff_gain(cfg.fft_size);
    const int n_syms = static_cast<int>(cfg.num_syms);

    iq_out.clear();
    iq_tuser.clear();
    if (clip_count) {
        *clip_count = 0;
    }

    std::vector<Complex16> sym_time;
    for (int sym = 0; sym < n_syms; ++sym) {
        radix2_dif_ifft_fixed(&grid_q[static_cast<size_t>(sym * n_fft)], n_fft, gain, sym_time, clip_count);
        const int cp = cp_len(cfg.fft_size, cfg.cp_type, sym);
        const uint8_t fbits = static_cast<uint8_t>(static_cast<uint8_t>(cfg.fft_size) & 0x3u);

        for (int c = 0; c < cp; ++c) {
            const int src = n_fft - cp + c;
            iq_out.push_back(sym_time[static_cast<size_t>(src)]);
            const uint8_t slot_start = (sym == 0 && c == 0) ? 1u : 0u;
            const uint8_t tuser = static_cast<uint8_t>(
                (slot_start << 7) | (fbits << 5) | (1u << 4) | (static_cast<uint8_t>(sym) & 0xFu));
            iq_tuser.push_back(tuser);
        }
        for (int n = 0; n < n_fft; ++n) {
            iq_out.push_back(sym_time[static_cast<size_t>(n)]);
            const uint8_t tuser = static_cast<uint8_t>(
                (fbits << 5) | (static_cast<uint8_t>(sym) & 0xFu));
            iq_tuser.push_back(tuser);
        }
    }
}

void nr_ifft_cp_float(
    const SlotConfig& cfg,
    const std::vector<ComplexF>& grid_f,
    std::vector<ComplexF>& iq_ref_out) {
    const int n_fft = fft_len(cfg.fft_size);
    const double scale = static_cast<double>(n_fft) / static_cast<double>(ifft_backoff_gain(cfg.fft_size));
    const int n_syms = static_cast<int>(cfg.num_syms);

    iq_ref_out.clear();
    for (int sym = 0; sym < n_syms; ++sym) {
        std::vector<ComplexF> sym_buf(
            grid_f.begin() + static_cast<ptrdiff_t>(sym * n_fft),
            grid_f.begin() + static_cast<ptrdiff_t>((sym + 1) * n_fft));
        nr_fft_radix2_float(sym_buf, true);
        for (auto& s : sym_buf) {
            s.re *= scale;
            s.im *= scale;
        }
        const int cp = cp_len(cfg.fft_size, cfg.cp_type, sym);
        for (int c = 0; c < cp; ++c) {
            iq_ref_out.push_back(sym_buf[static_cast<size_t>(n_fft - cp + c)]);
        }
        for (int n = 0; n < n_fft; ++n) {
            iq_ref_out.push_back(sym_buf[static_cast<size_t>(n)]);
        }
    }
}

} // namespace nr_phy
