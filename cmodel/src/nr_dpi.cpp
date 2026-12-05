#include "nr_dpi.h"
#include "nr_phy_model.hpp"

#include <vector>

namespace {

struct DpiContext {
    nr_phy::SlotConfig            last_cfg{};
    std::vector<uint8_t>          tb_buf;
    nr_phy::SlotResult            last_res{};
    std::vector<nr_phy::Complex16> rtl_iq_buf;
};

DpiContext& ctx() {
    static DpiContext g;
    return g;
}

nr_phy::SlotConfig make_cfg(
    int mod_order,
    int fft_size,
    int cp_type,
    int crc_type,
    int crc_bypass,
    int scram_en,
    int scram_reinit_sym,
    int tb_len_bytes,
    int rnti,
    int n_id,
    int cw_idx,
    int start_rb,
    int num_rb,
    int num_syms,
    int dmrs_sym_mask) {
    nr_phy::SlotConfig cfg;
    cfg.mod_order        = static_cast<nr_phy::ModOrder>(mod_order & 0x3);
    cfg.fft_size         = static_cast<nr_phy::FftSize>(fft_size & 0x3);
    cfg.cp_type          = static_cast<nr_phy::CpType>(cp_type & 0x1);
    cfg.crc_type         = static_cast<nr_phy::CrcType>(crc_type & 0x1);
    cfg.crc_bypass       = (crc_bypass != 0);
    cfg.scram_en         = (scram_en != 0);
    cfg.scram_reinit_sym = (scram_reinit_sym != 0);
    cfg.tb_len_bytes     = static_cast<uint16_t>(tb_len_bytes & 0xFFFF);
    cfg.rnti             = static_cast<uint16_t>(rnti & 0xFFFF);
    cfg.n_id             = static_cast<uint16_t>(n_id & 0x3FF);
    cfg.cw_idx           = static_cast<uint8_t>(cw_idx & 0x1);
    cfg.start_rb         = static_cast<uint8_t>(start_rb & 0xFF);
    cfg.num_rb           = static_cast<uint8_t>(num_rb & 0xFF);
    cfg.num_syms         = static_cast<uint8_t>(num_syms & 0xFF);
    cfg.dmrs_sym_mask    = static_cast<uint8_t>(dmrs_sym_mask & 0xFF);
    return cfg;
}

uint32_t pack_4bytes_le(const std::vector<uint8_t>& v, int word_idx) {
    const size_t base = static_cast<size_t>(word_idx) * 4u;
    uint32_t w = 0u;
    for (size_t k = 0; k < 4u; ++k) {
        if (base + k < v.size()) {
            w |= static_cast<uint32_t>(v[base + k]) << (8u * k);
        }
    }
    return w;
}

} // namespace

extern "C" {

void nr_dpi_reset() {
    auto& c = ctx();
    c.tb_buf.clear();
    c.rtl_iq_buf.clear();
    c.last_res = nr_phy::SlotResult{};
}

uint32_t nr_dpi_validate_cfg(
    int mod_order,
    int fft_size,
    int cp_type,
    int crc_type,
    int crc_bypass,
    int scram_en,
    int scram_reinit_sym,
    int tb_len_bytes,
    int rnti,
    int n_id,
    int cw_idx,
    int start_rb,
    int num_rb,
    int num_syms,
    int dmrs_sym_mask) {
    const auto cfg = make_cfg(
        mod_order, fft_size, cp_type, crc_type, crc_bypass,
        scram_en, scram_reinit_sym, tb_len_bytes, rnti, n_id,
        cw_idx, start_rb, num_rb, num_syms, dmrs_sym_mask);
    return static_cast<uint32_t>(nr_phy::validate_config(cfg));
}

void nr_dpi_push_tb_byte(int byte_val) {
    ctx().tb_buf.push_back(static_cast<uint8_t>(byte_val & 0xFF));
}

int nr_dpi_run_slot(
    int mod_order,
    int fft_size,
    int cp_type,
    int crc_type,
    int crc_bypass,
    int scram_en,
    int scram_reinit_sym,
    int tb_len_bytes,
    int rnti,
    int n_id,
    int cw_idx,
    int start_rb,
    int num_rb,
    int num_syms,
    int dmrs_sym_mask) {
    auto& c = ctx();
    c.last_cfg = make_cfg(
        mod_order, fft_size, cp_type, crc_type, crc_bypass,
        scram_en, scram_reinit_sym, tb_len_bytes, rnti, n_id,
        cw_idx, start_rb, num_rb, num_syms, dmrs_sym_mask);

    nr_phy::NrTxPipeline pipe;
    c.last_res = pipe.run(c.last_cfg, c.tb_buf);
    c.tb_buf.clear();
    return c.last_res.valid ? 0 : -1;
}

int nr_dpi_get_stage_len(int stage_id) {
    const auto& r = ctx().last_res;
    switch (stage_id) {
        case 0: return static_cast<int>(r.iq_out.size());
        case 1: return static_cast<int>((r.crc_bytes.size() + 3u) / 4u);
        case 2: return static_cast<int>((r.scram_bytes.size() + 3u) / 4u);
        case 3: return static_cast<int>(r.qam_syms.size());
        case 4: return static_cast<int>(r.re_grid.size());
        default: return 0;
    }
}

int nr_dpi_get_stage_byte_len(int stage_id) {
    const auto& r = ctx().last_res;
    if (stage_id == 1) return static_cast<int>(r.crc_bytes.size());
    if (stage_id == 2) return static_cast<int>(r.scram_bytes.size());
    return 0;
}

uint32_t nr_dpi_get_stage_word(int stage_id, int idx) {
    const auto& r = ctx().last_res;
    if (idx < 0) return 0u;
    const size_t uidx = static_cast<size_t>(idx);
    switch (stage_id) {
        case 0:
            return (uidx < r.iq_out.size()) ? r.iq_out[uidx].pack() : 0u;
        case 1:
            return pack_4bytes_le(r.crc_bytes, idx);
        case 2:
            return pack_4bytes_le(r.scram_bytes, idx);
        case 3:
            return (uidx < r.qam_syms.size()) ? r.qam_syms[uidx].pack() : 0u;
        case 4:
            return (uidx < r.re_grid.size()) ? r.re_grid[uidx].pack() : 0u;
        default:
            return 0u;
    }
}

uint32_t nr_dpi_get_iq_tuser(int idx) {
    const auto& r = ctx().last_res;
    if (idx < 0 || static_cast<size_t>(idx) >= r.iq_tuser.size()) return 0u;
    return static_cast<uint32_t>(r.iq_tuser[static_cast<size_t>(idx)]);
}

uint32_t nr_dpi_get_clip_count() {
    return ctx().last_res.clip_count;
}

double nr_dpi_get_last_evm_pct() {
    return ctx().last_res.evm_pct;
}

double nr_dpi_get_last_sqnr_db() {
    return ctx().last_res.sqnr_db;
}

void nr_dpi_clear_rtl_iq() {
    ctx().rtl_iq_buf.clear();
}

void nr_dpi_push_rtl_iq(uint32_t packed_iq) {
    ctx().rtl_iq_buf.push_back(nr_phy::Complex16::unpack(packed_iq));
}

double nr_dpi_eval_rtl_evm_pct() {
    const auto& c = ctx();
    if (!c.last_res.valid) return 999.0;
    nr_phy::NrRxAnalyzer rx;
    const auto eval = rx.evaluate(c.last_cfg, {}, c.rtl_iq_buf, &c.last_res.re_grid_f, 1e9);
    return eval.evm_pct;
}

}
