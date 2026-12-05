`timescale 1ns/1ps

package cmodel_dpi_uvm_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

    import "DPI-C" function void nr_dpi_reset();
    import "DPI-C" function int unsigned nr_dpi_validate_cfg(
        input int mod_order, input int fft_size, input int cp_type,
        input int crc_type, input int crc_bypass, input int scram_en,
        input int scram_reinit_sym, input int tb_len_bytes,
        input int rnti, input int n_id, input int cw_idx,
        input int start_rb, input int num_rb, input int num_syms,
        input int dmrs_sym_mask
    );
    import "DPI-C" function void nr_dpi_push_tb_byte(input int byte_val);
    import "DPI-C" function int nr_dpi_run_slot(
        input int mod_order, input int fft_size, input int cp_type,
        input int crc_type, input int crc_bypass, input int scram_en,
        input int scram_reinit_sym, input int tb_len_bytes,
        input int rnti, input int n_id, input int cw_idx,
        input int start_rb, input int num_rb, input int num_syms,
        input int dmrs_sym_mask
    );
    import "DPI-C" function int nr_dpi_get_stage_len(input int stage_id);
    import "DPI-C" function int unsigned nr_dpi_get_stage_word(input int stage_id, input int idx);
    import "DPI-C" function real nr_dpi_get_last_evm_pct();
    import "DPI-C" function real nr_dpi_get_last_sqnr_db();
    import "DPI-C" function void nr_dpi_clear_rtl_iq();
    import "DPI-C" function void nr_dpi_push_rtl_iq(input int unsigned packed_iq);
    import "DPI-C" function real nr_dpi_eval_rtl_evm_pct();

    class cmodel_dpi_smoke_test extends uvm_test;
        `uvm_component_utils(cmodel_dpi_smoke_test)

        function new(string name = "cmodel_dpi_smoke_test", uvm_component parent = null);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            int rc;
            int iq_len;
            real evm_tx, evm_rx, sqnr;
            int unsigned err;

            phase.raise_objection(this);

            err = nr_dpi_validate_cfg(0, 3, 0, 0, 0, 1, 0, 16, 1, 0, 0, 0, 4, 1, 0);
            if ((err & 32'h1) == 0) begin
                `uvm_error("CFG_ERR", "Expected ERR_FFT_SIZE flag")
            end

            nr_dpi_reset();
            for (int b = 0; b < 64; b++) begin
                nr_dpi_push_tb_byte((b * 29 + 7) & 8'hFF);
            end
            // 256-QAM, FFT-256, Normal CP, CRC24A, RNTI=0x1234, n_ID=42, 16 RB, 2 syms, DM-RS sym0
            rc = nr_dpi_run_slot(3, 2, 0, 0, 0, 1, 0, 64, 16'h1234, 42, 0, 0, 16, 2, 8'h01);
            if (rc != 0) begin
                `uvm_fatal("DPI_RUN", "nr_dpi_run_slot returned non-zero")
            end

            iq_len = nr_dpi_get_stage_len(0);
            nr_dpi_clear_rtl_iq();
            for (int i = 0; i < iq_len; i++) begin
                nr_dpi_push_rtl_iq(nr_dpi_get_stage_word(0, i));
            end

            evm_tx = nr_dpi_get_last_evm_pct();
            evm_rx = nr_dpi_eval_rtl_evm_pct();
            sqnr   = nr_dpi_get_last_sqnr_db();

            if (iq_len != (20 + 256) + (18 + 256)) begin
                `uvm_error("IQ_LEN", $sformatf("Unexpected IQ len=%0d", iq_len))
            end
            if (evm_tx >= 0.5 || evm_rx >= 0.5 || sqnr < 55.0) begin
                `uvm_error("DSP_METRIC", $sformatf("Bad metrics evm_tx=%.4f evm_rx=%.4f sqnr=%.2f", evm_tx, evm_rx, sqnr))
            end else begin
                `uvm_info("CMODEL_DPI_PASS", $sformatf(
                    "PASS [Phase 1 QuestaSim C++17 nr_dpi.dll Smoke]: 256-QAM FFT256 iq=%0d EVM=%.4f%% SQNR=%.2f dB",
                    iq_len, evm_rx, sqnr
                ), UVM_LOW)
            end

            phase.drop_objection(this);
        endtask
    endclass
endpackage

module tb_cmodel_dpi_uvm;
    import uvm_pkg::*;
    import cmodel_dpi_uvm_pkg::*;

    initial begin
        run_test();
    end
endmodule
