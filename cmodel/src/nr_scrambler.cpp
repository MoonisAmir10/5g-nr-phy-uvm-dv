#include "nr_phy_model.hpp"

namespace nr_phy {

namespace {

constexpr uint32_t kMask31 = 0x7FFFFFFFu;

inline uint32_t step_x1(uint32_t x1) {
    const uint32_t nb = ((x1 >> 3) ^ x1) & 1u;
    return ((x1 >> 1) | (nb << 30)) & kMask31;
}

inline uint32_t step_x2(uint32_t x2) {
    const uint32_t nb = ((x2 >> 3) ^ (x2 >> 2) ^ (x2 >> 1) ^ x2) & 1u;
    return ((x2 >> 1) | (nb << 30)) & kMask31;
}

struct FastTables {
    uint32_t x1_at_1600 = 0;
    std::array<uint32_t, 31> x2_cols{};
};

const FastTables& get_tables() {
    static const FastTables tbl = []() {
        FastTables t;
        uint32_t x1 = 1u;
        for (uint32_t i = 0; i < GoldScrambler::kNc; ++i) {
            x1 = step_x1(x1);
        }
        t.x1_at_1600 = x1;

        for (int col = 0; col < 31; ++col) {
            uint32_t s = 1u << col;
            for (uint32_t i = 0; i < GoldScrambler::kNc; ++i) {
                s = step_x2(s);
            }
            t.x2_cols[static_cast<size_t>(col)] = s;
        }
        return t;
    }();
    return tbl;
}

} // namespace

uint32_t GoldScrambler::compute_c_init(uint16_t rnti, uint16_t n_id, uint8_t cw_idx) {
    return ((static_cast<uint32_t>(rnti) << 15) |
            ((static_cast<uint32_t>(cw_idx) & 1u) << 14) |
            (static_cast<uint32_t>(n_id) & 0x3FFu)) &
           kMask31;
}

uint32_t GoldScrambler::compute_dmrs_c_init(uint16_t n_id, int sym_idx, int slot_idx) {
    // TS 38.211 Sec 7.4.1.1.1: c_init = (2^17 * (14*slot + sym + 1) * (2*n_id + 1) + 2*n_id) mod 2^31
    const uint64_t term1 =
        (1ULL << 17) * static_cast<uint64_t>(14 * slot_idx + sym_idx + 1) * static_cast<uint64_t>(2u * n_id + 1u);
    const uint64_t term2 = 2ULL * static_cast<uint64_t>(n_id);
    return static_cast<uint32_t>((term1 + term2) & kMask31);
}

std::array<uint32_t, 31> GoldScrambler::get_gf2_nc1600_matrix() {
    return get_tables().x2_cols;
}

uint32_t GoldScrambler::x1_nc1600_state() {
    return get_tables().x1_at_1600;
}

void GoldScrambler::init_iterative(uint32_t c_init) {
    x1_ = 1u;
    x2_ = c_init & kMask31;
    for (uint32_t i = 0; i < kNc; ++i) {
        x1_ = step_x1(x1_);
        x2_ = step_x2(x2_);
    }
}

void GoldScrambler::init_fast(uint32_t c_init) {
    const FastTables& tbl = get_tables();
    x1_ = tbl.x1_at_1600;
    const uint32_t seed = c_init & kMask31;
    uint32_t x2 = 0u;
    for (int col = 0; col < 31; ++col) {
        if (((seed >> col) & 1u) != 0u) {
            x2 ^= tbl.x2_cols[static_cast<size_t>(col)];
        }
    }
    x2_ = x2 & kMask31;
}

uint8_t GoldScrambler::next_bit() {
    const uint8_t out = static_cast<uint8_t>((x1_ ^ x2_) & 1u);
    x1_ = step_x1(x1_);
    x2_ = step_x2(x2_);
    return out;
}

uint8_t GoldScrambler::next_byte_msb() {
    uint8_t out = 0u;
    for (int bit_pos = 7; bit_pos >= 0; --bit_pos) {
        out |= static_cast<uint8_t>(next_bit() << bit_pos);
    }
    return out;
}

std::vector<uint8_t> nr_scramble_bytes(const std::vector<uint8_t>& in_bytes, uint32_t c_init, bool enable) {
    if (!enable) {
        return in_bytes;
    }
    GoldScrambler sc;
    sc.init_fast(c_init);
    std::vector<uint8_t> out(in_bytes.size(), 0u);
    for (size_t i = 0; i < in_bytes.size(); ++i) {
        out[i] = static_cast<uint8_t>(in_bytes[i] ^ sc.next_byte_msb());
    }
    return out;
}

} // namespace nr_phy
