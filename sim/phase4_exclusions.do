# ==============================================================================
# Auditable Phase 4 RTL Coverage Exclusions (QuestaSim 2024.1)
# Every waiver below corresponds strictly to a structurally unreachable path.
# Raw unexcluded metrics remain preserved in reports/phase4_merged.ucdb.
# ==============================================================================

# 1. axis_skid_buf: s_ready === !skid_valid. Line 47 (!m_valid) and Line 64
#    (m_ready && !skid_valid) only execute when skid_valid==0 -> s_ready===1 always.
coverage exclude -du work.axis_skid_buf -feccondrow 47 3 -reason EUR -comment "Unreachable: s_ready === !skid_valid and when m_valid==0, skid_valid is always 0"
coverage exclude -du work.axis_skid_buf -feccondrow 64 3 -reason EUR -comment "Unreachable: else-if only enters when !skid_valid, so s_ready is always 1"

# 2. nr_ifft_cp: cp_len_w is >= 4 in all 3GPP NR Normal/Extended CP configurations.
coverage exclude -du work.nr_ifft_cp -linerange 249 -code b -item b 2 -reason EUR -comment "3GPP NR CP length is strictly non-zero across all FFT/CP modes"
coverage exclude -du work.nr_ifft_cp -feccondrow 249 1 -reason EUR -comment "3GPP NR CP length is strictly non-zero across all FFT/CP modes"
coverage exclude -du work.nr_ifft_cp -ftrans state_q ST_BITREV->ST_EMIT_DATA -reason EUR -comment "cp_len_w == 0 unreachable in valid 3GPP NR CP modes"

# 3. nr_ifft_cp / nr_re_dmrs_mapper: start_slot_i transitions from active non-IDLE
#    states are prevented by nr_axi4l_csr masking slot_start_pulse with !slot_busy_i.
coverage exclude -du work.nr_ifft_cp -ftrans state_q ST_IFFT->ST_LOAD -reason EUR -comment "CSR gates slot_start_pulse behind !slot_busy_i"
coverage exclude -du work.nr_ifft_cp -ftrans state_q ST_BITREV->ST_LOAD -reason EUR -comment "CSR gates slot_start_pulse behind !slot_busy_i"
coverage exclude -du work.nr_ifft_cp -ftrans state_q ST_EMIT_CP->ST_LOAD -reason EUR -comment "CSR gates slot_start_pulse behind !slot_busy_i"
coverage exclude -du work.nr_re_dmrs_mapper -ftrans state_q ST_DMRS_SKIP->ST_ZERO_MEM -reason EUR -comment "CSR gates slot_start_pulse behind !slot_busy_i"
coverage exclude -du work.nr_re_dmrs_mapper -ftrans state_q ST_EMIT_SYM->ST_ZERO_MEM -reason EUR -comment "CSR gates slot_start_pulse behind !slot_busy_i"
