// ============================================================================
// File: tb/uvm/env/nr_dpi_predictor.sv
// Project: 5G NR Downlink PDSCH Baseband Transmitter
// Description: UVM predictor observing AXI4-Lite CSRs and incoming AXI4-S
//              TB packets, calling C++17 cmodel via DPI-C, and driving both
//              nr_scoreboard and nr_cov_collector.
// ============================================================================
`uvm_analysis_imp_decl(_axil)
`uvm_analysis_imp_decl(_tx)

import "DPI-C" function void nr_dpi_reset();
import "DPI-C" function int unsigned nr_dpi_validate_cfg(
    input int mod_order, input int fft_size, input int cp_type,
    input int crc_type, input int crc_bypass, input int scram_en,
    input int scram_reinit_sym, input int tb_len_bytes, input int rnti,
    input int n_id, input int cw_idx, input int start_rb,
    input int num_rb, input int num_syms, input int dmrs_sym_mask
);
import "DPI-C" function void nr_dpi_push_tb_byte(input int byte_val);
import "DPI-C" function int nr_dpi_run_slot(
    input int mod_order, input int fft_size, input int cp_type,
    input int crc_type, input int crc_bypass, input int scram_en,
    input int scram_reinit_sym, input int tb_len_bytes, input int rnti,
    input int n_id, input int cw_idx, input int start_rb,
    input int num_rb, input int num_syms, input int dmrs_sym_mask
);
import "DPI-C" function int nr_dpi_get_stage_len(input int stage_id);
import "DPI-C" function int unsigned nr_dpi_get_stage_word(input int stage_id, input int idx);
import "DPI-C" function int unsigned nr_dpi_get_iq_tuser(input int idx);
import "DPI-C" function int unsigned nr_dpi_get_clip_count();
import "DPI-C" function real nr_dpi_get_last_evm_pct();
import "DPI-C" function void nr_dpi_clear_rtl_iq();
import "DPI-C" function void nr_dpi_push_rtl_iq(input int unsigned packed_iq);
import "DPI-C" function real nr_dpi_eval_rtl_evm_pct();

class nr_dpi_predictor extends uvm_component;
    `uvm_component_utils(nr_dpi_predictor)

    uvm_analysis_imp_axil #(axi4l_seq_item, nr_dpi_predictor) axil_imp;
    uvm_analysis_imp_tx   #(axis_seq_item,  nr_dpi_predictor) tx_imp;

    uvm_analysis_port #(nr_slot_txn) pred_ap;
    uvm_analysis_port #(nr_slot_txn) cov_ap;

    axis_cfg rx_cfg_ref;

    // Shadowed register image
    bit        sh_en;
    bit [2:0]  sh_dbg_tap;
    bit        sh_loopback;
    bit [31:0] sh_cfg_slot;
    bit [31:0] sh_cfg_scram;
    bit [31:0] sh_cfg_grid;

    bit        awaiting_tb_valid;
    bit        dut_busy;
    nr_slot_txn pending_cfg;

    function new(string name = "nr_dpi_predictor", uvm_component parent = null);
        super.new(name, parent);
        axil_imp = new("axil_imp", this);
        tx_imp   = new("tx_imp",   this);
        pred_ap  = new("pred_ap",  this);
        cov_ap   = new("cov_ap",   this);
        reset_shadows();
    endfunction

    function void reset_shadows();
        sh_en              = 1'b0;
        sh_dbg_tap         = 3'd0;
        sh_loopback        = 1'b0;
        sh_cfg_slot        = 32'h0001_0080;
        sh_cfg_scram       = 32'h0000_0001;
        sh_cfg_grid        = 32'h0001_0400;
        awaiting_tb_valid  = 1'b0;
        dut_busy           = 1'b0;
        pending_cfg        = null;
    endfunction

    function void notify_soft_rst();
        if (dut_busy || awaiting_tb_valid) begin
            nr_slot_txn ev = nr_slot_txn::type_id::create("cov_soft_rst");
            ev.is_cov_event_only   = 1'b1;
            ev.ev_soft_rst_midslot = 1'b1;
            cov_ap.write(ev);
        end
        awaiting_tb_valid = 1'b0;
        dut_busy          = 1'b0;
        pending_cfg       = null;
    endfunction

    function void notify_slot_done();
        dut_busy = 1'b0;
    endfunction

    function nr_slot_txn snapshot_cfg();
        nr_slot_txn c = nr_slot_txn::type_id::create("cfg_snap");
        c.mod_order        = sh_cfg_slot[1:0];
        c.fft_size         = sh_cfg_slot[3:2];
        c.cp_type          = sh_cfg_slot[4];
        c.crc_type         = sh_cfg_slot[5];
        c.crc_bypass       = sh_cfg_slot[6];
        c.scram_en         = sh_cfg_slot[7];
        c.tb_len_bytes     = sh_cfg_slot[19:8];
        c.rnti             = sh_cfg_scram[15:0];
        c.n_id             = sh_cfg_scram[25:16];
        c.cw_idx           = sh_cfg_scram[26];
        c.scram_reinit_sym = sh_cfg_scram[31];
        c.start_rb         = sh_cfg_grid[7:0];
        c.num_rb           = sh_cfg_grid[15:8];
        c.num_syms         = sh_cfg_grid[23:16];
        c.dmrs_sym_mask    = sh_cfg_grid[31:24];
        c.dbg_tap_sel      = sh_dbg_tap;
        c.loopback_bypass  = sh_loopback;
        c.stall_profile    = (rx_cfg_ref != null) ? rx_cfg_ref.stall_profile : 0;
        return c;
    endfunction

    function void write_axil(axi4l_seq_item tr);
        if (tr.resp != 2'b00) begin
            nr_slot_txn ev = nr_slot_txn::type_id::create("cov_slverr");
            ev.is_cov_event_only  = 1'b1;
            ev.ev_slverr_unmapped = 1'b1;
            cov_ap.write(ev);
            return;
        end
        if (!tr.is_write) return;

        case (tr.addr[7:2])
            6'h00: begin
                if (tr.wstrb[0]) begin
                    sh_en          = tr.data[0];
                    sh_dbg_tap     = tr.data[5:3];
                    sh_loopback    = tr.data[6];
                    if (tr.data[1]) begin
                        notify_soft_rst();
                    end else if (tr.data[2] && sh_en) begin
                        if (dut_busy) begin
                            nr_slot_txn ev = nr_slot_txn::type_id::create("cov_start_busy");
                            ev.is_cov_event_only   = 1'b1;
                            ev.ev_start_while_busy = 1'b1;
                            cov_ap.write(ev);
                        end else begin
                            nr_slot_txn snap = snapshot_cfg();
                            int unsigned err_flags = sh_loopback ? 32'd0 : nr_dpi_validate_cfg(
                                int'(snap.mod_order), int'(snap.fft_size), int'(snap.cp_type),
                                int'(snap.crc_type), int'(snap.crc_bypass), int'(snap.scram_en),
                                int'(snap.scram_reinit_sym), int'(snap.tb_len_bytes),
                                int'(snap.rnti), int'(snap.n_id), int'(snap.cw_idx),
                                int'(snap.start_rb), int'(snap.num_rb), int'(snap.num_syms),
                                int'(snap.dmrs_sym_mask)
                            );
                            if (err_flags != 0) begin
                                nr_slot_txn ev = nr_slot_txn::type_id::create("cov_cfg_err");
                                ev.is_cov_event_only = 1'b1;
                                ev.ev_cfg_err_fft    = err_flags[0];
                                ev.ev_cfg_err_rb     = err_flags[1];
                                ev.ev_cfg_err_syms   = err_flags[2];
                                ev.ev_cfg_err_len    = err_flags[3];
                                cov_ap.write(ev);
                            end else begin
                                awaiting_tb_valid = 1'b1;
                                dut_busy          = 1'b1;
                                pending_cfg       = snap;
                            end
                        end
                    end
                end
            end
            6'h01: begin
                if (tr.wstrb[0]) sh_cfg_slot[ 7: 0] = tr.data[ 7: 0];
                if (tr.wstrb[1]) sh_cfg_slot[15: 8] = tr.data[15: 8];
                if (tr.wstrb[2]) sh_cfg_slot[23:16] = tr.data[23:16];
                if (tr.wstrb[3]) sh_cfg_slot[31:24] = tr.data[31:24];
                sh_cfg_slot &= 32'h000F_FFFF;
            end
            6'h02: begin
                if (tr.wstrb[0]) sh_cfg_scram[ 7: 0] = tr.data[ 7: 0];
                if (tr.wstrb[1]) sh_cfg_scram[15: 8] = tr.data[15: 8];
                if (tr.wstrb[2]) sh_cfg_scram[23:16] = tr.data[23:16];
                if (tr.wstrb[3]) sh_cfg_scram[31:24] = tr.data[31:24];
                sh_cfg_scram &= 32'h87FF_FFFF;
            end
            6'h03: begin
                if (tr.wstrb[0]) sh_cfg_grid[ 7: 0] = tr.data[ 7: 0];
                if (tr.wstrb[1]) sh_cfg_grid[15: 8] = tr.data[15: 8];
                if (tr.wstrb[2]) sh_cfg_grid[23:16] = tr.data[23:16];
                if (tr.wstrb[3]) sh_cfg_grid[31:24] = tr.data[31:24];
            end
            default: ;
        endcase
    endfunction

    function int unsigned expected_iq_count(nr_slot_txn cfg);
        int unsigned nfft = (cfg.fft_size == 0) ? 64 : ((cfg.fft_size == 1) ? 128 : 256);
        int unsigned acc  = 0;
        for (int s = 0; s < int'(cfg.num_syms); s++) begin
            int unsigned cp;
            if (cfg.cp_type) begin
                cp = (cfg.fft_size == 0) ? 16 : ((cfg.fft_size == 1) ? 32 : 64);
            end else begin
                case (cfg.fft_size)
                    0:       cp = (s == 0) ? 5 : 4;
                    1:       cp = (s == 0) ? 10 : 9;
                    default: cp = (s == 0) ? 20 : 18;
                endcase
            end
            acc += nfft + cp;
        end
        return acc;
    endfunction

    function void write_tx(axis_seq_item tx_pkt);
        byte unsigned in_bs[$];
        nr_slot_txn   exp;
        int           rc;
        int           n_words;

        if (!awaiting_tb_valid || (pending_cfg == null)) begin
            return;
        end

        exp = pending_cfg;
        exp.stall_profile = (rx_cfg_ref != null) ? rx_cfg_ref.stall_profile : 0;

        if (exp.loopback_bypass) begin
            exp.ev_loopback_bypass = 1'b1;
            foreach (tx_pkt.words[i]) exp.exp_words.push_back(tx_pkt.words[i]);
            exp.exp_word_cnt = exp.exp_words.size();
            pred_ap.write(exp);
            cov_ap.write(exp);
            awaiting_tb_valid = 1'b0;
            return;
        end

        tx_pkt.unpack_bytes(in_bs);
        if (in_bs.size() < int'(exp.tb_len_bytes)) begin
            // Underflow corner: RTL drains padded slot cleanly to TLAST
            exp.ev_underflow           = 1'b1;
            exp.expect_underflow_drain = 1'b1;
            exp.exp_word_cnt           = expected_iq_count(exp);
            pred_ap.write(exp);
            cov_ap.write(exp);
            awaiting_tb_valid = 1'b0;
            return;
        end
        if (in_bs.size() > int'(exp.tb_len_bytes)) begin
            exp.ev_overflow = 1'b1;
        end

        exp.tb_bytes.delete();
        for (int i = 0; i < int'(exp.tb_len_bytes); i++) begin
            exp.tb_bytes.push_back(in_bs[i]);
        end

        nr_dpi_reset();
        for (int i = 0; i < int'(exp.tb_len_bytes); i++) begin
            nr_dpi_push_tb_byte(int'(in_bs[i]));
        end
        rc = nr_dpi_run_slot(
            int'(exp.mod_order), int'(exp.fft_size), int'(exp.cp_type),
            int'(exp.crc_type), int'(exp.crc_bypass), int'(exp.scram_en),
            int'(exp.scram_reinit_sym), int'(exp.tb_len_bytes),
            int'(exp.rnti), int'(exp.n_id), int'(exp.cw_idx),
            int'(exp.start_rb), int'(exp.num_rb), int'(exp.num_syms),
            int'(exp.dmrs_sym_mask)
        );
        if (rc != 0) begin
            `uvm_error("PRED", "nr_dpi_run_slot returned error on validated slot")
            awaiting_tb_valid = 1'b0;
            return;
        end

        n_words = nr_dpi_get_stage_len(int'(exp.dbg_tap_sel));
        exp.exp_word_cnt = n_words;
        for (int i = 0; i < n_words; i++) begin
            exp.exp_words.push_back(nr_dpi_get_stage_word(int'(exp.dbg_tap_sel), i));
            if (exp.dbg_tap_sel == 3'd0) begin
                exp.exp_tusers.push_back(8'(nr_dpi_get_iq_tuser(i)));
            end
        end
        exp.ref_clip_cnt = nr_dpi_get_clip_count();
        exp.ref_evm_pct  = nr_dpi_get_last_evm_pct();

        pred_ap.write(exp);
        cov_ap.write(exp);
        awaiting_tb_valid = 1'b0;
    endfunction
endclass
