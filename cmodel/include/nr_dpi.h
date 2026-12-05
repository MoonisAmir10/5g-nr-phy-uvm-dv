#pragma once

#include <cstdint>

#ifdef __cplusplus
extern "C" {
#endif

// Stage selector IDs matching CTRL.DBG_TAP_SEL / nr_dpi_get_stage_*
// 0 = Stage 5 IFFT+CP I/Q out (Complex16 packed: {im[15:0], re[15:0]})
// 1 = Stage 1 CRC bytes (4 bytes/word LE: b0 | b1<<8 | b2<<16 | b3<<24)
// 2 = Stage 2 Scrambler bytes (4 bytes/word LE)
// 3 = Stage 3 QAM symbols (Complex16 packed)
// 4 = Stage 4 RE+DM-RS grid bins (Complex16 packed)
// 5 = Stage 1/2 exact byte length selector helper via nr_dpi_get_stage_byte_len

void     nr_dpi_reset();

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
    int dmrs_sym_mask);

void     nr_dpi_push_tb_byte(int byte_val);

int      nr_dpi_run_slot(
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
    int dmrs_sym_mask);

int      nr_dpi_get_stage_len(int stage_id);
int      nr_dpi_get_stage_byte_len(int stage_id);
uint32_t nr_dpi_get_stage_word(int stage_id, int idx);
uint32_t nr_dpi_get_iq_tuser(int idx);
uint32_t nr_dpi_get_clip_count();
double   nr_dpi_get_last_evm_pct();
double   nr_dpi_get_last_sqnr_db();

void     nr_dpi_clear_rtl_iq();
void     nr_dpi_push_rtl_iq(uint32_t packed_iq);
double   nr_dpi_eval_rtl_evm_pct();

#ifdef __cplusplus
}
#endif
