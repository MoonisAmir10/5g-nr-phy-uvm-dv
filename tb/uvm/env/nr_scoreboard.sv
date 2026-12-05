// ============================================================================
// File: tb/uvm/env/nr_scoreboard.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: Self-checking UVM scoreboard comparing observed AXI4-S IQ or
//              debug-tap packets against DPI-C predicted words, TUSER, and EVM.
// ============================================================================
`uvm_analysis_imp_decl(_exp)
`uvm_analysis_imp_decl(_act)

class nr_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(nr_scoreboard)

    uvm_analysis_imp_exp #(nr_slot_txn,   nr_scoreboard) exp_imp;
    uvm_analysis_imp_act #(axis_seq_item, nr_scoreboard) act_imp;

    nr_slot_txn      exp_q[$];
    nr_dpi_predictor pred_ref;
    int unsigned     slots_passed = 0;
    int unsigned     slots_failed = 0;
    real             max_obs_evm  = 0.0;

    function new(string name = "nr_scoreboard", uvm_component parent = null);
        super.new(name, parent);
        exp_imp = new("exp_imp", this);
        act_imp = new("act_imp", this);
    endfunction

    function void flush_on_soft_rst();
        exp_q.delete();
    endfunction

    function void write_exp(nr_slot_txn exp);
        exp_q.push_back(exp);
    endfunction

    function void write_act(axis_seq_item act);
        nr_slot_txn exp;
        int         mismatches = 0;

        if (pred_ref != null) pred_ref.notify_slot_done();

        if (exp_q.size() == 0) begin
            `uvm_error("SB_UNEXP", $sformatf("Unexpected AXI4-S RX packet (%0d beats)", act.words.size()))
            slots_failed++;
            return;
        end
        exp = exp_q.pop_front();

        if (act.words.size() != int'(exp.exp_word_cnt)) begin
            `uvm_error("SB_LEN", $sformatf("Length mismatch (tap=%0d loopback=%0b): got=%0d exp=%0d",
                                           exp.dbg_tap_sel, exp.loopback_bypass,
                                           act.words.size(), exp.exp_word_cnt))
            slots_failed++;
            return;
        end

        if (exp.expect_underflow_drain) begin
            slots_passed++;
            return;
        end

        for (int i = 0; i < act.words.size(); i++) begin
            if (act.words[i] !== exp.exp_words[i]) begin
                if (mismatches < 5) begin
                    `uvm_error("SB_DATA", $sformatf("Word mismatch tap=%0d idx=%0d got=0x%08x exp=0x%08x",
                                                    exp.dbg_tap_sel, i, act.words[i], exp.exp_words[i]))
                end
                mismatches++;
            end
            if (!exp.loopback_bypass && (exp.dbg_tap_sel == 3'd0)) begin
                if (act.tusers[i] !== exp.exp_tusers[i]) begin
                    if (mismatches < 5) begin
                        `uvm_error("SB_TUSER", $sformatf("TUSER mismatch idx=%0d got=0x%02x exp=0x%02x",
                                                         i, act.tusers[i], exp.exp_tusers[i]))
                    end
                    mismatches++;
                end
            end
        end

        if (!exp.loopback_bypass && (exp.dbg_tap_sel == 3'd0)) begin
            real rtl_evm;
            real evm_diff;
            int  rc;
            nr_dpi_reset();
            foreach (exp.tb_bytes[i]) nr_dpi_push_tb_byte(int'(exp.tb_bytes[i]));
            rc = nr_dpi_run_slot(
                int'(exp.mod_order), int'(exp.fft_size), int'(exp.cp_type),
                int'(exp.crc_type), int'(exp.crc_bypass), int'(exp.scram_en),
                int'(exp.scram_reinit_sym), int'(exp.tb_len_bytes),
                int'(exp.rnti), int'(exp.n_id), int'(exp.cw_idx),
                int'(exp.start_rb), int'(exp.num_rb), int'(exp.num_syms),
                int'(exp.dmrs_sym_mask)
            );
            nr_dpi_clear_rtl_iq();
            foreach (act.words[i]) nr_dpi_push_rtl_iq(act.words[i]);
            rtl_evm  = nr_dpi_eval_rtl_evm_pct();
            evm_diff = (rtl_evm > exp.ref_evm_pct) ? (rtl_evm - exp.ref_evm_pct) : (exp.ref_evm_pct - rtl_evm);
            if ((rc != 0) || (evm_diff > 1e-3)) begin
                `uvm_error("SB_EVM", $sformatf("RTL vs C-Model EVM mismatch: rtl=%0.4f%% ref=%0.4f%%",
                                               rtl_evm, exp.ref_evm_pct))
                mismatches++;
            end
            if ((exp.ref_clip_cnt == 0) && (rtl_evm > max_obs_evm)) begin
                max_obs_evm = rtl_evm;
            end
            if ((exp.ref_clip_cnt == 0) && (rtl_evm >= 0.05)) begin
                `uvm_error("SB_EVM", $sformatf("Unclipped EVM exceeds limit: %0.4f%%", rtl_evm))
                mismatches++;
            end
        end

        if (mismatches == 0) begin
            slots_passed++;
        end else begin
            slots_failed++;
        end
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (exp_q.size() != 0) begin
            `uvm_error("SB_DANGLING", $sformatf("%0d expected slot(s) still pending in scoreboard", exp_q.size()))
        end
        if (slots_failed != 0) begin
            `uvm_error("SB_FAIL", $sformatf("Scoreboard recorded %0d failing slot(s)", slots_failed))
        end else begin
            `uvm_info("SB_SUMMARY", $sformatf("PASS: %0d slot(s) verified bit-exact; max unclipped EVM=%0.4f%%",
                                              slots_passed, max_obs_evm), UVM_LOW)
        end
    endfunction
endclass
