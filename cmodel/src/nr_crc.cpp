#include "nr_phy_model.hpp"

namespace nr_phy {

namespace {

uint32_t compute_crc(const std::vector<uint8_t>& bytes, uint32_t poly, int width) {
    const uint32_t mask = (width == 24) ? 0x00FFFFFFu : 0x0000FFFFu;
    const uint32_t top_shift = static_cast<uint32_t>(width - 1);
    uint32_t reg = 0u;
    for (uint8_t b : bytes) {
        for (int bit_pos = 7; bit_pos >= 0; --bit_pos) {
            const uint32_t in_bit = (static_cast<uint32_t>(b) >> bit_pos) & 1u;
            const uint32_t fb = ((reg >> top_shift) ^ in_bit) & 1u;
            reg = (reg << 1) & mask;
            if (fb != 0u) {
                reg ^= poly;
            }
        }
    }
    return reg & mask;
}

} // namespace

std::vector<uint8_t> nr_crc_attach(const std::vector<uint8_t>& tb, CrcType type, bool bypass) {
    if (bypass) {
        return tb;
    }
    std::vector<uint8_t> out = tb;
    if (type == CrcType::CRC24A) {
        // 3GPP TS 38.212 Sec 5.1: g_CRC24A(D), lower 24 bits = 0x864CFB
        const uint32_t crc = compute_crc(tb, 0x00864CFBu, 24);
        out.push_back(static_cast<uint8_t>((crc >> 16) & 0xFFu));
        out.push_back(static_cast<uint8_t>((crc >> 8) & 0xFFu));
        out.push_back(static_cast<uint8_t>(crc & 0xFFu));
    } else {
        // 3GPP TS 38.212 Sec 5.1: g_CRC16(D), lower 16 bits = 0x1021
        const uint32_t crc = compute_crc(tb, 0x00001021u, 16);
        out.push_back(static_cast<uint8_t>((crc >> 8) & 0xFFu));
        out.push_back(static_cast<uint8_t>(crc & 0xFFu));
    }
    return out;
}

bool nr_crc_check(const std::vector<uint8_t>& tb_with_crc, CrcType type, bool bypass) {
    if (bypass) {
        return true;
    }
    if (type == CrcType::CRC24A) {
        if (tb_with_crc.size() < 4) {
            return false;
        }
        return compute_crc(tb_with_crc, 0x00864CFBu, 24) == 0u;
    }
    if (tb_with_crc.size() < 3) {
        return false;
    }
    return compute_crc(tb_with_crc, 0x00001021u, 16) == 0u;
}

} // namespace nr_phy
