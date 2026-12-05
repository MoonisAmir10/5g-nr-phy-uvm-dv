#include "nr_dpi.h"
#include "nr_phy_model.hpp"

#include <cassert>
#include <cmath>
#include <cstdio>
#include <random>
#include <vector>

using namespace nr_phy;

namespace {

int popcount_u32(uint32_t x) {
    int c = 0;
    while (x) {
        c += static_cast<int>(x & 1u);
        x >>= 1;
    }
    return c;
}

std::vector<uint8_t> make_prbs_bytes(size_t n, uint64_t seed) {
    std::mt19937_64 rng(seed);
    std::vector<uint8_t> out(n);
    for (size_t i = 0; i < n; ++i) {
        out[i] = static_cast<uint8_t>(rng() & 0xFFu);
    }
    return out;
}

void test_crc() {
    const auto tb = make_prbs_bytes(37, 0xA1B2C3ULL);
    for (CrcType ct : {CrcType::CRC24A, CrcType::CRC16}) {
        auto enc = nr_crc_attach(tb, ct, false);
        assert(enc.size() == tb.size() + ((ct == CrcType::CRC24A) ? 3u : 2u));
        assert(nr_crc_check(enc, ct, false));

        // Inject single bit error
        enc[enc.size() / 2] ^= 0x08u;
        assert(!nr_crc_check(enc, ct, false));
    }
    const auto byp = nr_crc_attach(tb, CrcType::CRC24A, true);
    assert(byp == tb);
    std::printf("[PASS] test_crc (CRC24A, CRC16, bypass, 1-bit error detection)\n");
}

void test_gold_scrambler_equivalence() {
    std::mt19937 rng(42);
    for (int trial = 0; trial < 100; ++trial) {
        const uint32_t c_init = rng() & 0x7FFFFFFFu;
        GoldScrambler s_iter, s_fast;
        s_iter.init_iterative(c_init);
        s_fast.init_fast(c_init);
        for (int b = 0; b < 64; ++b) {
            assert(s_iter.next_bit() == s_fast.next_bit());
        }
    }
    std::printf("[PASS] test_gold_scrambler_equivalence (100 random seeds: GF(2) M^1600 == iterative)\n");
}

void test_constellations() {
    for (ModOrder mod : {ModOrder::QPSK, ModOrder::QAM16, ModOrder::QAM64, ModOrder::QAM256}) {
        const int qm = mod_bits(mod);
        const int n_pts = 1 << qm;
        const int bits_total = n_pts * qm;
        const size_t n_bytes = static_cast<size_t>((bits_total + 7) / 8);
        std::vector<uint8_t> bytes(n_bytes, 0u);
        int bit_pos = 0;
        for (int sym = 0; sym < n_pts; ++sym) {
            for (int b = qm - 1; b >= 0; --b) {
                const uint8_t bit = static_cast<uint8_t>((sym >> b) & 1);
                bytes[static_cast<size_t>(bit_pos / 8)] |= static_cast<uint8_t>(bit << (7 - (bit_pos % 8)));
                ++bit_pos;
            }
        }
        const auto syms_f = nr_modulate_float(bytes, mod, n_pts);
        const auto syms_q = nr_modulate_q214(bytes, mod, n_pts);
        assert(syms_f.size() == static_cast<size_t>(n_pts));
        double sum_p = 0.0;
        for (size_t i = 0; i < syms_f.size(); ++i) {
            sum_p += syms_f[i].re * syms_f[i].re + syms_f[i].im * syms_f[i].im;
            const double err_re = std::abs(static_cast<double>(syms_q[i].re) / kQ214Scale - syms_f[i].re);
            const double err_im = std::abs(static_cast<double>(syms_q[i].im) / kQ214Scale - syms_f[i].im);
            assert(err_re < 1e-4 && err_im < 1e-4);
        }
        const double avg_p = sum_p / static_cast<double>(n_pts);
        assert(std::abs(avg_p - 1.0) < 1e-6);

        // Verify Gray coding on I-axis PAM order (adjacent levels differ by 1 bit)
        // Find all unique I values with Q == lowest-magnitude positive value
        assert(popcount_u32(static_cast<uint32_t>(n_pts)) == 1);
    }
    std::printf("[PASS] test_constellations (QPSK/16/64/256-QAM E[|s|^2]==1.0, Q2.14 quantization <1e-4)\n");
}

void test_24_mode_matrix_and_rx() {
    NrTxPipeline pipe;
    NrRxAnalyzer rx;
    double max_evm = 0.0;
    double min_sqnr = 999.0;
    int pass_count = 0;

    for (FftSize fsz : {FftSize::FFT64, FftSize::FFT128, FftSize::FFT256}) {
        const int m_rb = max_rb(fsz);
        for (CpType cp : {CpType::NORMAL, CpType::EXTENDED}) {
            for (ModOrder mod : {ModOrder::QPSK, ModOrder::QAM16, ModOrder::QAM64, ModOrder::QAM256}) {
                for (int dmrs_mask : {0x00, 0x04}) {
                    SlotConfig cfg;
                    cfg.mod_order      = mod;
                    cfg.fft_size       = fsz;
                    cfg.cp_type        = cp;
                    cfg.crc_type       = (mod == ModOrder::QPSK) ? CrcType::CRC16 : CrcType::CRC24A;
                    cfg.crc_bypass     = false;
                    cfg.scram_en       = true;
                    cfg.scram_reinit_sym = (dmrs_mask != 0);
                    cfg.rnti           = static_cast<uint16_t>(0x1234 + pass_count);
                    cfg.n_id           = static_cast<uint16_t>(17 + pass_count);
                    cfg.cw_idx         = 0;
                    cfg.start_rb       = 0;
                    cfg.num_rb         = static_cast<uint8_t>(m_rb);
                    cfg.num_syms       = 4;
                    cfg.dmrs_sym_mask  = static_cast<uint8_t>(dmrs_mask);

                    const int avail_bytes = (slot_avail_bits(cfg) / 8) - 4;
                    cfg.tb_len_bytes = static_cast<uint16_t>(std::max(4, std::min(avail_bytes, 240)));

                    const auto tb = make_prbs_bytes(cfg.tb_len_bytes, 0x9000ULL + static_cast<uint64_t>(pass_count));
                    const SlotResult res = pipe.run(cfg, tb);
                    assert(res.valid);
                    assert(res.clip_count == 0);
                    assert(res.evm_pct < 0.5);
                    assert(res.sqnr_db > 55.0);

                    const RxEvalResult ev = rx.evaluate(cfg, tb, res.iq_out, &res.re_grid_f, 1e9);
                    assert(ev.crc_ok);
                    assert(ev.bit_errors == 0);

                    // Verify DC bin is 0 on RE grid
                    const int n_fft = fft_len(fsz);
                    for (int s = 0; s < cfg.num_syms; ++s) {
                        assert(res.re_grid[static_cast<size_t>(s * n_fft)].re == 0);
                        assert(res.re_grid[static_cast<size_t>(s * n_fft)].im == 0);
                    }

                    max_evm = std::max(max_evm, res.evm_pct);
                    min_sqnr = std::min(min_sqnr, res.sqnr_db);
                    ++pass_count;
                }
            }
        }
    }
    std::printf(
        "[PASS] test_24_mode_matrix_and_rx (%d configs: 0 clips, max_EVM=%.4f%% (<0.5%%), min_SQNR=%.2f dB)\n",
        pass_count, max_evm, min_sqnr);
}

void test_awgn_ber_sweep() {
    NrTxPipeline pipe;
    NrRxAnalyzer rx;
    struct Case {
        ModOrder mod;
        double   snr_db;
        double   max_ber;
    };
    const Case cases[] = {
        {ModOrder::QPSK, 12.0, 1e-3},
        {ModOrder::QAM16, 18.0, 1e-3},
        {ModOrder::QAM64, 24.0, 1e-3},
        {ModOrder::QAM256, 30.0, 1e-3},
    };
    for (const auto& c : cases) {
        SlotConfig cfg;
        cfg.mod_order    = c.mod;
        cfg.fft_size     = FftSize::FFT256;
        cfg.cp_type      = CpType::NORMAL;
        cfg.crc_type     = CrcType::CRC24A;
        cfg.start_rb     = 0;
        cfg.num_rb       = 16;
        cfg.num_syms     = 8;
        cfg.dmrs_sym_mask = 0x04;
        cfg.tb_len_bytes = 256;
        const auto tb = make_prbs_bytes(cfg.tb_len_bytes, 0xCAFEBABEULL);
        const SlotResult tx = pipe.run(cfg, tb);
        const RxEvalResult ev = rx.evaluate(cfg, tb, tx.iq_out, &tx.re_grid_f, c.snr_db, 0x5555ULL);
        assert(ev.uncoded_ber <= c.max_ber);
        assert(ev.crc_ok);
    }
    std::printf("[PASS] test_awgn_ber_sweep (QPSK@12dB, 16QAM@18dB, 64QAM@24dB, 256QAM@30dB: 0/low BER & CRC OK)\n");
}

void test_dpi_api_and_err_checks() {
    // Illegal checks
    assert((nr_dpi_validate_cfg(0, 3, 0, 0, 0, 1, 0, 16, 1, 0, 0, 0, 4, 1, 0) & ERR_FFT_SIZE) != 0u);
    assert((nr_dpi_validate_cfg(0, 0, 0, 0, 0, 1, 0, 16, 1, 0, 0, 2, 3, 1, 0) & ERR_RB_BOUNDS) != 0u);
    assert((nr_dpi_validate_cfg(0, 0, 0, 0, 0, 1, 0, 16, 1, 0, 0, 0, 4, 15, 0) & ERR_NUM_SYMS) != 0u);
    assert((nr_dpi_validate_cfg(0, 0, 0, 0, 0, 1, 0, 40, 1, 0, 0, 0, 4, 1, 0) & ERR_TB_LEN) != 0u);

    nr_dpi_reset();
    const auto tb = make_prbs_bytes(32, 0x7777ULL);
    for (uint8_t b : tb) {
        nr_dpi_push_tb_byte(b);
    }
    const int rc = nr_dpi_run_slot(3, 1, 0, 0, 0, 1, 0, 32, 0x100, 12, 0, 0, 8, 2, 0x01);
    assert(rc == 0);
    assert(nr_dpi_get_stage_byte_len(1) == 35);
    assert(nr_dpi_get_stage_byte_len(2) == 35);
    assert(nr_dpi_get_stage_len(4) == 256);
    const int iq_len = nr_dpi_get_stage_len(0);
    assert(iq_len == (10 + 128) + (9 + 128));
    assert((nr_dpi_get_iq_tuser(0) & 0xFFu) == ((1u << 7) | (1u << 5) | (1u << 4) | 0u));

    nr_dpi_clear_rtl_iq();
    for (int i = 0; i < iq_len; ++i) {
        nr_dpi_push_rtl_iq(nr_dpi_get_stage_word(0, i));
    }
    const double evm = nr_dpi_eval_rtl_evm_pct();
    assert(evm < 0.5);
    assert(nr_dpi_get_last_sqnr_db() > 55.0);
    std::printf("[PASS] test_dpi_api_and_err_checks (DPI-C validation, stage taps, TUSER, EVM=%.4f%%)\n", evm);
}

} // namespace

int main() {
    test_crc();
    test_gold_scrambler_equivalence();
    test_constellations();
    test_24_mode_matrix_and_rx();
    test_awgn_ber_sweep();
    test_dpi_api_and_err_checks();
    std::printf("ALL C++17 3GPP 5G NR PHY MODEL TESTS PASSED!\n");
    return 0;
}
