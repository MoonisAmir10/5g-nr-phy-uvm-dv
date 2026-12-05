#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <vector>

namespace nr_phy {

enum class ModOrder : uint8_t {
    QPSK   = 0,
    QAM16  = 1,
    QAM64  = 2,
    QAM256 = 3,
};

enum class FftSize : uint8_t {
    FFT64  = 0,
    FFT128 = 1,
    FFT256 = 2,
};

enum class CpType : uint8_t {
    NORMAL   = 0,
    EXTENDED = 1,
};

enum class CrcType : uint8_t {
    CRC24A = 0,
    CRC16  = 1,
};

// Error status bits matching AXI4-Lite ERR_STAT (offset 0x1C)
constexpr uint16_t ERR_FFT_SIZE  = 1u << 0;
constexpr uint16_t ERR_RB_BOUNDS = 1u << 1;
constexpr uint16_t ERR_NUM_SYMS  = 1u << 2;
constexpr uint16_t ERR_TB_LEN    = 1u << 3;

// Signed Q2.14 complex sample: unity 1.0 == 16384 (0x4000), peak < 2.0 (32767)
struct Complex16 {
    int16_t re = 0;
    int16_t im = 0;

    uint32_t pack() const {
        const uint32_t lo = static_cast<uint16_t>(re);
        const uint32_t hi = static_cast<uint16_t>(im);
        return (hi << 16) | lo;
    }

    static Complex16 unpack(uint32_t w) {
        return Complex16{
            static_cast<int16_t>(w & 0xFFFFu),
            static_cast<int16_t>((w >> 16) & 0xFFFFu),
        };
    }
};

struct ComplexF {
    double re = 0.0;
    double im = 0.0;
};

struct SlotConfig {
    ModOrder mod_order       = ModOrder::QPSK;
    FftSize  fft_size        = FftSize::FFT64;
    CpType   cp_type         = CpType::NORMAL;
    CrcType  crc_type        = CrcType::CRC24A;
    bool     crc_bypass      = false;
    bool     scram_en        = true;
    bool     scram_reinit_sym = false;
    uint16_t tb_len_bytes    = 16;
    uint16_t rnti            = 1;
    uint16_t n_id            = 0;
    uint8_t  cw_idx          = 0;
    uint8_t  start_rb        = 0;
    uint8_t  num_rb          = 4;
    uint8_t  num_syms        = 1;
    uint8_t  dmrs_sym_mask   = 0;
};

struct SlotResult {
    bool                  valid = false;
    uint16_t              err_flags = 0;
    std::vector<uint8_t>  crc_bytes;      // Stage 1: TB + attached CRC bytes
    std::vector<uint8_t>  scram_bytes;    // Stage 2: Scrambled TB+CRC bytes (MSB-first/byte)
    std::vector<Complex16> qam_syms;      // Stage 3: Mapped QAM symbols (Q2.14)
    std::vector<ComplexF>  qam_syms_f;    // Stage 3: Floating-point reference QAM
    std::vector<Complex16> re_grid;       // Stage 4: Natural-order FFT subcarriers across slot
    std::vector<ComplexF>  re_grid_f;     // Stage 4: Floating-point RE grid
    std::vector<Complex16> iq_out;        // Stage 5: Fixed-point IFFT + CP stream (Q2.14)
    std::vector<uint8_t>   iq_tuser;      // Stage 5: AXI4-Stream TUSER[7:0] per sample
    std::vector<ComplexF>  iq_ref_f;      // Stage 5: Floating-point IFFT + CP (same backoff)
    uint32_t               clip_count = 0;
    double                 evm_pct    = 0.0;
    double                 sqnr_db    = 0.0;
};

struct RxEvalResult {
    bool                 crc_ok     = false;
    double               evm_pct    = 0.0;
    double               sqnr_db    = 0.0;
    double               uncoded_ber = 0.0;
    uint32_t             bit_errors = 0;
    uint32_t             total_bits = 0;
    std::vector<uint8_t> rx_tb_bytes;
};

// Geometry & Configuration helpers
int      fft_len(FftSize sz);
int      max_rb(FftSize sz);
int      mod_bits(ModOrder m);
int      cp_len(FftSize sz, CpType cp, int sym_idx);
int      ifft_backoff_gain(FftSize sz); // Returns 32 (FFT64) or 64 (FFT128/FFT256)
int      slot_data_re_count(const SlotConfig& cfg);
int      slot_avail_bits(const SlotConfig& cfg);
uint16_t validate_config(const SlotConfig& cfg);

// Stage 1: CRC (TS 38.212 Sec 5.1)
std::vector<uint8_t> nr_crc_attach(const std::vector<uint8_t>& tb, CrcType type, bool bypass);
bool                 nr_crc_check(const std::vector<uint8_t>& tb_with_crc, CrcType type, bool bypass);

// Stage 2: Gold Scrambler (TS 38.211 Sec 5.2.1, Nc=1600)
class GoldScrambler {
public:
    static constexpr uint32_t kNc = 1600u;

    static uint32_t compute_c_init(uint16_t rnti, uint16_t n_id, uint8_t cw_idx);
    static uint32_t compute_dmrs_c_init(uint16_t n_id, int sym_idx, int slot_idx = 0);
    static std::array<uint32_t, 31> get_gf2_nc1600_matrix();
    static uint32_t x1_nc1600_state();

    void     init_iterative(uint32_t c_init);
    void     init_fast(uint32_t c_init);
    uint8_t  next_bit();
    uint8_t  next_byte_msb();

private:
    uint32_t x1_ = 1u;
    uint32_t x2_ = 0u;
};

std::vector<uint8_t> nr_scramble_bytes(const std::vector<uint8_t>& in_bytes, uint32_t c_init, bool enable);

// Stage 3: Gray QAM Mapper (TS 38.211 Sec 5.1)
constexpr double kQ214Scale = 16384.0;
constexpr int16_t kDmrsQpskAmpQ214 = 11585; // round(16384 / sqrt(2))

std::vector<Complex16> nr_modulate_q214(const std::vector<uint8_t>& bytes, ModOrder mod, int num_data_res);
std::vector<ComplexF>  nr_modulate_float(const std::vector<uint8_t>& bytes, ModOrder mod, int num_data_res);
std::vector<uint8_t>   nr_demodulate_hard(const std::vector<ComplexF>& syms, ModOrder mod, size_t expected_bytes);

// Stage 4: RE & Type-1 DM-RS Mapper (TS 38.211 Sec 7.4.1.1)
int sc_to_fft_bin(int sc_idx, int n_fft, int n_rb_max);
void nr_re_dmrs_map(
    const SlotConfig& cfg,
    const std::vector<Complex16>& data_syms_q,
    const std::vector<ComplexF>& data_syms_f,
    std::vector<Complex16>& grid_q,
    std::vector<ComplexF>& grid_f);

// Stage 5: Radix-2 DIF IFFT + Cyclic Prefix (TS 38.211 Sec 5.3)
void nr_ifft_cp_fixed(
    const SlotConfig& cfg,
    const std::vector<Complex16>& grid_q,
    std::vector<Complex16>& iq_out,
    std::vector<uint8_t>& iq_tuser,
    uint32_t* clip_count = nullptr);

void nr_ifft_cp_float(
    const SlotConfig& cfg,
    const std::vector<ComplexF>& grid_f,
    std::vector<ComplexF>& iq_ref_out);

void nr_fft_radix2_float(std::vector<ComplexF>& buf, bool inverse);

// Unified Pipeline + RX EVM / AWGN / BER Analyzer
class NrTxPipeline {
public:
    SlotResult run(const SlotConfig& cfg, const std::vector<uint8_t>& tb_bytes) const;
};

class NrRxAnalyzer {
public:
    RxEvalResult evaluate(
        const SlotConfig& cfg,
        const std::vector<uint8_t>& expected_tb_bytes,
        const std::vector<Complex16>& iq_samples,
        const std::vector<ComplexF>* ref_grid_f = nullptr,
        double snr_db = 1e9,
        uint64_t noise_seed = 0x12345678ULL) const;
};

} // namespace nr_phy
